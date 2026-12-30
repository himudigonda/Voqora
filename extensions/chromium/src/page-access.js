import { MAX_PAGE_CHARS } from "./config.js";
import { pageChangedError, restrictedPageError } from "./errors.js";

const PAGE_SCRIPT = "src/page-text.js";
const PAGE_GONE = /no tab with id|no frame with id|was removed|was closed/i;

export function createPageAccess(scripting) {
	async function run(target, func, args = []) {
		try {
			await scripting.executeScript({ target, files: [PAGE_SCRIPT] });
			const injections = await scripting.executeScript({ target, func, args });
			const texts = injections.map((injection) => injection?.result);
			return (
				texts.find(
					(text) => typeof text === "string" && text.trim().length > 0,
				) ?? ""
			);
		} catch (error) {
			throw PAGE_GONE.test(String(error?.message))
				? pageChangedError()
				: restrictedPageError();
		}
	}

	return Object.freeze({
		selection: (tabId) =>
			run(
				{ tabId, allFrames: true },
				() => globalThis.VoqoraPageText?.selectedText(window) ?? "",
			),
		pageText: (tabId) =>
			run(
				{ tabId },
				(maxChars) =>
					globalThis.VoqoraPageText.extractReadableText(document, {
						isHidden: globalThis.VoqoraPageText.browserIsHidden(window),
						maxChars,
					}),
				[MAX_PAGE_CHARS],
			),
	});
}
