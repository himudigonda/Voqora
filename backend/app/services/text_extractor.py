"""TextExtractor — TXT / DOCX / Markdown / EPUB / HTML → audiobook page pipeline.

Mirrors the PDFExtractor interface so audiobook_service.py can route to
either class based on meta["file_ext"] without branching everywhere.

All file-system writes are atomic (tmp+rename). All methods are sync;
callers wrap in run_in_executor when called from async code.
"""

import codecs
import functools
import io
import os
import re
import uuid
from collections.abc import Iterable, Sequence

from PIL import Image, ImageDraw, ImageFont

from app.core.config import settings
from app.core.logging import get_logger
from app.services.audiobook_store import AudiobookStore
from app.services.epub_reader import read_epub_document, read_epub_member
from app.services.import_limits import ImportLimitError, require_openable_text
from app.services.markup_text import MarkupDocument, read_html_document, table_block
from app.services.text_normalizer import strip_markdown_for_narration

log = get_logger(__name__)

DOCX_DAMAGED = "This DOCX is damaged and cannot be opened."
COVER_VERSION = b"voqora-text-cover-2"
COVER_FONTS = (
    ("/System/Library/Fonts/HelveticaNeue.ttc", 0),
    ("/System/Library/Fonts/Helvetica.ttc", 0),
)

_WORDS_PER_PAGE = 400
_CHARS_PER_PAGE = 6000
_BINARY_SNIFF_BYTES = 2048
_UTF16_BOMS = (codecs.BOM_UTF16_LE, codecs.BOM_UTF16_BE)

MARKUP_EXTENSIONS = frozenset({".epub", ".html", ".htm"})
_COVER_IMAGE_FORMATS = ("JPEG", "PNG", "GIF", "WEBP")
_COVER_IMAGE_MAX_SIZE = (1200, 1680)


@functools.lru_cache(maxsize=2)
def _load_markup_document(path: str, _mtime_ns: int, _size: int) -> MarkupDocument:
    if path.lower().endswith(".epub"):
        return read_epub_document(path)
    return read_html_document(path)


class TextExtractor:
    _MAX_REPLACEMENT_CHAR_RATIO = 0.05

    @classmethod
    def read_text(cls, source_path: str) -> str:
        """Return the full plain-text content of a TXT, MD, DOCX, EPUB, or HTML file."""
        ext = os.path.splitext(source_path)[1].lower()
        if ext == ".docx":
            return require_openable_text(cls._read_docx_text(source_path))
        if ext in MARKUP_EXTENSIONS:
            return "\n\n".join(cls._markup_document(source_path).blocks)
        with open(source_path, "rb") as f:
            raw = f.read()
        text = cls._decode_text(raw)
        if cls._looks_binary(raw, text):
            raise ValueError(
                "This file doesn't look like readable text — it may be a "
                "binary or corrupted file with a .txt/.md extension."
            )
        return require_openable_text(text)

    @staticmethod
    def _decode_text(raw: bytes) -> str:
        if raw.startswith(_UTF16_BOMS):
            return raw.decode("utf-16", errors="replace")
        try:
            return raw.decode("utf-8-sig")
        except UnicodeDecodeError:
            return raw.decode("cp1252", errors="replace")

    @classmethod
    def _looks_binary(cls, raw: bytes, text: str) -> bool:
        if not raw.startswith(_UTF16_BOMS) and b"\x00" in raw[:_BINARY_SNIFF_BYTES]:
            return True
        if not text:
            return False
        return text.count("�") / len(text) > cls._MAX_REPLACEMENT_CHAR_RATIO

    @staticmethod
    def _markup_document(source_path: str) -> MarkupDocument:
        stat = os.stat(source_path)
        return _load_markup_document(source_path, stat.st_mtime_ns, stat.st_size)

    @classmethod
    def read_metadata(cls, source_path: str) -> tuple[str | None, str | None]:
        """Return the (title, author) a document declares about itself."""
        if os.path.splitext(source_path)[1].lower() not in MARKUP_EXTENSIONS:
            return None, None
        document = cls._markup_document(source_path)
        return document.title, document.author

    @classmethod
    def _read_docx_text(cls, source_path: str) -> str:
        return "\n\n".join(text for text, _ in cls._docx_blocks(source_path))

    @classmethod
    def _docx_blocks(cls, source_path: str) -> list[tuple[str, str]]:
        """Read a DOCX in document order, including table content.

        `doc.paragraphs` alone omits table cell text entirely — tables live
        in the separate `doc.tables` collection, unordered relative to
        paragraphs — so a document with a table would silently lose that
        content. Walking `doc.element.body`'s raw XML children in order is
        the standard python-docx way to interleave both. Table rows are
        rendered pipe-delimited so the downstream cleaning pipeline
        (Gemini's table rule, or the local Markdown normalizer) recognizes
        them as tabular content instead of just losing the structure.
        """
        from docx import Document
        from docx.oxml.ns import qn
        from docx.table import Table
        from docx.text.paragraph import Paragraph

        try:
            doc = Document(source_path)
        except Exception as exc:
            raise ImportLimitError(DOCX_DAMAGED) from exc
        blocks: list[tuple[str, str]] = []
        for child in doc.element.body.iterchildren():
            if child.tag == qn("w:p"):
                paragraph = Paragraph(child, doc)
                if paragraph.text.strip():
                    style = paragraph.style
                    blocks.append(
                        (
                            paragraph.text,
                            (style.name if style is not None else "") or "",
                        )
                    )
            elif child.tag == qn("w:tbl"):
                table = Table(child, doc)
                rows = [
                    [c.text.strip() for c in row.cells]
                    for row in table.rows
                    if any(c.text.strip() for c in row.cells)
                ]
                block = table_block(rows)
                if block:
                    blocks.append((block, ""))
        return blocks

    # A blank line inside a code fence must not end its block.
    _FENCE_RE = re.compile(r"^ {0,3}(?:```|~~~)")

    @classmethod
    def _split_blocks(cls, text: str) -> list[str]:
        """Split on blank lines, but never inside a fenced code block."""
        lines = text.split("\n")
        blocks: list[str] = []
        current: list[str] = []
        in_fence = False
        fence_at = -1
        for i, line in enumerate(lines):
            if cls._FENCE_RE.match(line):
                in_fence = not in_fence
                fence_at = i
                current.append(line)
                continue
            if not line.strip() and not in_fence:
                if current:
                    blocks.append("\n".join(current))
                    current = []
                continue
            current.append(line)
        if in_fence:
            return cls._split_blocks(
                "\n".join(lines[:fence_at] + lines[fence_at + 1 :])
            )
        if current:
            blocks.append("\n".join(current))
        return blocks

    _SENTENCE_END_RE = re.compile(r"(?<=[.!?])\s+|(?<=[。！？])")

    @staticmethod
    def _fits_page(words: int, chars: int) -> bool:
        return words <= _WORDS_PER_PAGE and chars <= _CHARS_PER_PAGE

    @classmethod
    def _split_line(cls, line: str) -> list[str]:
        if cls._fits_page(len(line.split()), len(line)):
            return [line]
        units: list[str] = []
        for sentence in cls._SENTENCE_END_RE.split(line):
            words = sentence.split()
            for start in range(0, len(words), _WORDS_PER_PAGE):
                piece = " ".join(words[start : start + _WORDS_PER_PAGE])
                units.extend(
                    piece[offset : offset + _CHARS_PER_PAGE]
                    for offset in range(0, len(piece), _CHARS_PER_PAGE)
                )
        return units

    @classmethod
    def _chunk_oversized(cls, para: str) -> list[str]:
        """Break a paragraph longer than a page at line, then sentence, then
        word boundaries. A code fence that spans chunks is closed and reopened,
        so its contents never read as prose."""
        chunks: list[str] = []
        current: list[str] = []
        words = chars = 0
        fence: str | None = None
        for line in para.split("\n"):
            is_marker = cls._FENCE_RE.match(line) is not None
            closes_fence = is_marker and fence is not None
            for unit in cls._split_line(line):
                unit_words = len(unit.split())
                fits = cls._fits_page(words + unit_words, chars + len(unit))
                if current and not fits and not closes_fence:
                    if fence is not None:
                        current.append(fence.strip()[:3])
                    chunks.append("\n".join(current))
                    current = [] if fence is None else [fence]
                    words = chars = 0
                current.append(unit)
                words += unit_words
                chars += len(unit)
            if is_marker:
                fence = None if closes_fence else line
        if current:
            chunks.append("\n".join(current))
        return chunks

    @classmethod
    def _paragraphs(cls, text: str) -> list[str]:
        text = text.replace("\r\n", "\n").replace("\r", "\n")
        raw_paras = cls._split_blocks(text)
        paragraphs: list[str] = []
        for para in (p.strip() for p in raw_paras):
            if not para:
                continue
            if cls._fits_page(len(para.split()), len(para)):
                paragraphs.append(para)
            else:
                paragraphs.extend(c for c in cls._chunk_oversized(para) if c.strip())
        return paragraphs

    @classmethod
    def _paginate(cls, paragraphs: list[str]) -> tuple[list[str], list[int]]:
        pages: list[str] = []
        start_pages: list[int] = []
        current: list[str] = []
        words = chars = 0

        for para in paragraphs:
            para_words = len(para.split())
            if current and not cls._fits_page(words + para_words, chars + len(para)):
                pages.append("\n\n".join(current))
                current = []
                words = chars = 0
            start_pages.append(len(pages) + 1)
            current.append(para)
            words += para_words
            chars += len(para)

        if current:
            pages.append("\n\n".join(current))

        return (pages if pages else [""]), start_pages

    @classmethod
    def split_pages(cls, text: str) -> list[str]:
        """Split text into ~_WORDS_PER_PAGE-word pages at paragraph boundaries."""
        pages, _ = cls._paginate(cls._paragraphs(text))
        return pages

    @classmethod
    def page_count(cls, source_path: str) -> int:
        text = cls.read_text(source_path)
        return len(cls.split_pages(text))

    @classmethod
    def is_image_only(cls, source_path: str) -> bool:
        return False

    @classmethod
    def sample_word_count(cls, source_path: str) -> int:
        text = cls.read_text(source_path)
        pages = cls.split_pages(text)
        n = len(pages)
        if n == 0:
            return 0
        indices = sorted({0, n // 2, n - 1})
        samples = [len(pages[i].split()) for i in indices]
        return sum(samples) // len(samples)

    @classmethod
    def sample_char_count(cls, source_path: str) -> int:
        text = cls.read_text(source_path)
        pages = cls.split_pages(text)
        n = len(pages)
        if n == 0:
            return 0
        indices = sorted({0, n // 2, n - 1})
        samples = [len(pages[i]) for i in indices]
        return sum(samples) // len(samples)

    @classmethod
    def extract_one(cls, book_id: str, page_num: int) -> None:
        """Write page_num (1-indexed) to pages/{n:03d}.txt.

        On first call for a book, splits and writes ALL pages at once so
        subsequent calls for pages 2..N find their files and skip I/O.
        """
        out = AudiobookStore.page_raw_path(book_id, page_num)
        if os.path.exists(out):
            return

        meta = AudiobookStore.read_meta(book_id) or {}
        file_ext = meta.get("file_ext", "txt")
        source_path = AudiobookStore.source_file_path(book_id, file_ext)

        text = cls.read_text(source_path)
        pages = cls.split_pages(text)

        for i, page_text in enumerate(pages, start=1):
            p = AudiobookStore.page_raw_path(book_id, i)
            if not os.path.exists(p):
                cls._atomic_write(p, page_text)

    @classmethod
    def read_outline(cls, source_path: str) -> list[dict] | None:
        extension = os.path.splitext(source_path)[1].lower()
        if extension == ".docx":
            return cls._docx_headings(source_path)
        if extension == ".md":
            return cls._markdown_headings(source_path)
        if extension in MARKUP_EXTENSIONS:
            return cls._markup_headings(source_path)
        return None

    @classmethod
    def _outline_at_blocks(
        cls, blocks: Sequence[str], marks: Iterable[tuple[int, str, int]]
    ) -> list[dict] | None:
        paragraphs = cls._paragraphs("\n\n".join(blocks))
        if not paragraphs:
            return None
        _, start_pages = cls._paginate(paragraphs)
        offsets: list[int] = []
        paragraph_index = 0
        for block in blocks:
            offsets.append(paragraph_index)
            paragraph_index += len(cls._paragraphs(block))
        headings: list[dict] = []
        for block_index, title, level in marks:
            position = (
                offsets[block_index] if block_index < len(offsets) else paragraph_index
            )
            headings.append(
                {
                    "title": title,
                    "start_page": start_pages[min(position, len(start_pages) - 1)],
                    "level": level,
                }
            )
        return headings or None

    @classmethod
    def _markup_headings(cls, source_path: str) -> list[dict] | None:
        try:
            document = cls._markup_document(source_path)
        except Exception:
            log.warning(
                "markup.heading_read_failed",
                extra={"failure_code": "markup_heading_read_failed"},
                exc_info=True,
            )
            return None
        return cls._outline_at_blocks(
            document.blocks,
            ((h.block_index, h.title, h.level) for h in document.chapters),
        )

    @classmethod
    def _docx_headings(cls, source_path: str) -> list[dict] | None:
        try:
            blocks = cls._docx_blocks(source_path)
            marks: list[tuple[int, str, int]] = []
            for index, (text, style_name) in enumerate(blocks):
                title = " ".join(text.split())
                if style_name.startswith("Heading") and title:
                    suffix = style_name[len("Heading") :].strip()
                    marks.append((index, title, int(suffix) if suffix.isdigit() else 1))
            return cls._outline_at_blocks([text for text, _ in blocks], marks)
        except Exception:
            log.warning(
                "docx.heading_read_failed",
                extra={"failure_code": "docx_heading_read_failed"},
                exc_info=True,
            )
            return None

    @classmethod
    def _markdown_headings(cls, source_path: str) -> list[dict] | None:
        try:
            with open(source_path, "rb") as file:
                paragraphs = cls._paragraphs(cls._decode_text(file.read()))
        except OSError:
            log.warning(
                "markdown.heading_read_failed",
                extra={"failure_code": "markdown_heading_read_failed"},
                exc_info=True,
            )
            return None
        if not paragraphs:
            return None
        _, start_pages = cls._paginate(paragraphs)
        headings: list[dict] = []
        for paragraph, start_page in zip(paragraphs, start_pages, strict=True):
            in_fence = False
            for line in paragraph.split("\n"):
                if cls._FENCE_RE.match(line):
                    in_fence = not in_fence
                    continue
                parsed = None if in_fence else cls._parse_md_header(line)
                if parsed is not None:
                    level, title = parsed
                    headings.append(
                        {"title": title, "start_page": start_page, "level": level}
                    )
        return headings or None

    @staticmethod
    def _parse_md_header(line: str) -> tuple[int, str] | None:
        stripped = line.strip()
        hashes = len(stripped) - len(stripped.lstrip("#"))
        if (
            hashes < 1
            or hashes > 2
            or hashes >= len(stripped)
            or stripped[hashes] != " "
        ):
            return None
        title = stripped[hashes:].strip()
        without_closer = title.rstrip("#")
        if without_closer != title and (
            not without_closer or without_closer[-1] == " "
        ):
            title = without_closer.rstrip()
        return (hashes, title) if title else None

    _HEADING_RE = re.compile(r"^ {0,3}#{1,6}\s+(.+)$", re.MULTILINE)

    @classmethod
    def detect_markdown_sections(cls, source_path: str, page_count: int) -> list[dict]:
        """Chapter detection for a Markdown source with no LLM call.

        Only meaningful for .md sources, which have real '#'..'######'
        structural headings to key off of — plain TXT/DOCX have no
        comparable local signal, so those still fall back to one section
        (the caller only calls this for file_ext == "md"). Page-granularity,
        not exact offsets: keyed off the same _WORDS_PER_PAGE split used at
        extraction time, so a heading is attributed to whichever synthetic
        page it landed on. Returns [] if no headings are found, so the
        caller falls back to its existing single-section default.
        """
        text = cls.read_text(source_path)
        pages = cls.split_pages(text)
        if not pages:
            return []

        starts: list[tuple[int, str]] = []
        for i, page_text in enumerate(pages, start=1):
            m = cls._HEADING_RE.search(page_text)
            if m:
                title = strip_markdown_for_narration(m.group(1)).strip()
                if title:
                    starts.append((i, title))
        if not starts:
            return []

        sections: list[dict] = []
        for idx, (start_page, title) in enumerate(starts):
            end_page = starts[idx + 1][0] - 1 if idx + 1 < len(starts) else page_count
            sections.append(
                {
                    "title": title,
                    "start_page": start_page,
                    "end_page": max(start_page, end_page),
                }
            )
        if sections[0]["start_page"] > 1:
            sections.insert(
                0,
                {
                    "title": "Front Matter",
                    "start_page": 1,
                    "end_page": sections[0]["start_page"] - 1,
                },
            )
        return sections

    @classmethod
    def render_cover(cls, book_id: str) -> None:
        """Render the first page as a cover, matching how PDF covers look. Skip if already exists."""
        out = AudiobookStore.cover_path(book_id)
        if cls.cover_is_current(out):
            return

        meta = AudiobookStore.read_meta(book_id) or {}
        ext = (meta.get("file_ext") or "txt").lstrip(".")
        if ext.lower() == "epub":
            image = cls._epub_cover_jpeg(AudiobookStore.source_file_path(book_id, ext))
            if image is not None:
                cls._atomic_write_bytes(out, image)
                return
        title = (meta.get("title") or "").strip()
        if title.lower().endswith(f".{ext.lower()}"):
            title = title[: -len(ext) - 1]
        title = " ".join(title.replace("_", " ").split()) or "Untitled"
        source_path = AudiobookStore.source_file_path(book_id, ext)
        try:
            body = strip_markdown_for_narration(cls.read_text(source_path)[:4000])
        except Exception:
            body = ""

        width, height, margin = 600, 840, 56
        img = Image.new("RGB", (width, height), color=(250, 248, 244))
        draw = ImageDraw.Draw(img)
        title_font = cls._cover_font(40, bold=True)
        body_font = cls._cover_font(18)
        label_font = cls._cover_font(15)

        y = margin + 8
        for line in cls._wrap(draw, title, title_font, width - 2 * margin)[:4]:
            draw.text((margin, y), line, font=title_font, fill=(28, 24, 22))
            y += 50
        y += 14
        draw.rectangle([margin, y, margin + 64, y + 4], fill=(204, 120, 92))
        y += 32

        for paragraph in body.split("\n"):
            paragraph = paragraph.strip()
            if not paragraph or paragraph == title:
                continue
            for line in cls._wrap(draw, paragraph, body_font, width - 2 * margin):
                if y > height - margin - 60:
                    break
                draw.text((margin, y), line, font=body_font, fill=(110, 104, 98))
                y += 27
            y += 12
            if y > height - margin - 60:
                break

        label = f".{ext.upper()}"
        label_width = draw.textlength(label, font=label_font)
        draw.text(
            (width - margin - label_width, height - margin - 10),
            label,
            font=label_font,
            fill=(160, 152, 144),
        )

        buf = io.BytesIO()
        img.save(buf, format="JPEG", quality=88, optimize=True, comment=COVER_VERSION)
        cls._atomic_write_bytes(out, buf.getvalue())

    @classmethod
    def _epub_cover_jpeg(cls, source_path: str) -> bytes | None:
        try:
            member = cls._markup_document(source_path).cover_member
            if member is None:
                return None
            data = read_epub_member(source_path, member, settings.MAX_EPUB_COVER_BYTES)
            return cls._cover_image_jpeg(data)
        except Exception:
            log.warning(
                "epub.cover_read_failed",
                extra={"failure_code": "epub_cover_read_failed"},
                exc_info=True,
            )
            return None

    @staticmethod
    def _cover_image_jpeg(data: bytes) -> bytes | None:
        with Image.open(io.BytesIO(data), formats=_COVER_IMAGE_FORMATS) as source:
            if source.width * source.height > settings.MAX_COVER_IMAGE_PIXELS:
                log.warning(
                    "epub.cover_too_large",
                    extra={"failure_code": "epub_cover_too_large"},
                )
                return None
            source.draft("RGB", _COVER_IMAGE_MAX_SIZE)
            source.thumbnail(_COVER_IMAGE_MAX_SIZE)
            rgba = source.convert("RGBA")
        image = Image.new("RGB", rgba.size, color=(255, 255, 255))
        image.paste(rgba, mask=rgba.getchannel("A"))
        buffer = io.BytesIO()
        image.save(
            buffer, format="JPEG", quality=88, optimize=True, comment=COVER_VERSION
        )
        return buffer.getvalue()

    @staticmethod
    def cover_is_current(path: str) -> bool:
        try:
            with Image.open(path) as img:
                return img.info.get("comment") == COVER_VERSION
        except Exception:
            return False

    @staticmethod
    def _cover_font(
        size: int, bold: bool = False
    ) -> ImageFont.ImageFont | ImageFont.FreeTypeFont:
        for path, index in COVER_FONTS:
            try:
                return ImageFont.truetype(path, size, index=index + int(bold))
            except Exception:
                continue
        try:
            return ImageFont.load_default(size=size)
        except Exception:
            return ImageFont.load_default()

    @staticmethod
    def _wrap(draw: ImageDraw.ImageDraw, text: str, font, max_width: int) -> list[str]:
        lines: list[str] = []
        current = ""
        for word in text.split():
            while draw.textlength(word, font=font) > max_width and len(word) > 1:
                cut = len(word) - 1
                while cut > 1 and draw.textlength(word[:cut], font=font) > max_width:
                    cut -= 1
                if current:
                    lines.append(current)
                    current = ""
                lines.append(word[:cut])
                word = word[cut:]
            candidate = f"{current} {word}".strip()
            if current and draw.textlength(candidate, font=font) > max_width:
                lines.append(current)
                current = word
            else:
                current = candidate
        if current:
            lines.append(current)
        return lines

    @staticmethod
    def _atomic_write(path: str, text: str) -> None:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        tmp = f"{path}.{uuid.uuid4().hex}.tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            f.write(text)
        os.replace(tmp, path)

    @staticmethod
    def _atomic_write_bytes(path: str, data: bytes) -> None:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        tmp = f"{path}.{uuid.uuid4().hex}.tmp"
        with open(tmp, "wb") as f:
            f.write(data)
        os.replace(tmp, path)
