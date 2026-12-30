import { BUSY_RETRY_DELAYS_MS, MAX_PAGE_CHARS, SPEAK_MODE } from "./config.js";
import { splitIntoChunks } from "./chunking.js";
import { ErrorCode, noPageTextError, noSelectionError } from "./errors.js";
import { requireSettings } from "./settings.js";

function cleaned(text) {
  return typeof text === "string" ? text.trim().slice(0, MAX_PAGE_CHARS).trim() : "";
}

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

export function createReader({ settingsArea, createClient, pageAccess, wait = sleep }) {
  let currentReading = 0;

  async function client() {
    return createClient(await requireSettings(settingsArea));
  }

  async function speakWhenAccepted(voqora, part, mode, isCurrent) {
    for (const delay of BUSY_RETRY_DELAYS_MS) {
      try {
        await voqora.speak(part, mode);
        return;
      } catch (error) {
        if (error?.code !== ErrorCode.rateLimited) {
          throw error;
        }
      }
      await wait(delay);
      if (!isCurrent()) {
        return;
      }
    }
    await voqora.speak(part, mode);
  }

  async function readText(text) {
    currentReading += 1;
    const reading = currentReading;
    const isCurrent = () => reading === currentReading;
    const parts = splitIntoChunks(text);
    const voqora = await client();
    for (const [index, part] of parts.entries()) {
      if (!isCurrent()) {
        break;
      }
      await speakWhenAccepted(voqora, part, index === 0 ? SPEAK_MODE.replace : SPEAK_MODE.queue, isCurrent);
    }
    return { total: parts.length };
  }

  return Object.freeze({
    async readSelection({ tabId, selectionText } = {}) {
      let text = cleaned(selectionText);
      if (text.length === 0 && Number.isInteger(tabId)) {
        text = cleaned(await pageAccess.selection(tabId));
      }
      if (text.length === 0) {
        throw noSelectionError();
      }
      return readText(text);
    },

    async readPage({ tabId } = {}) {
      if (!Number.isInteger(tabId)) {
        throw noPageTextError();
      }
      const text = cleaned(await pageAccess.pageText(tabId));
      if (text.length === 0) {
        throw noPageTextError();
      }
      return readText(text);
    },

    async stop() {
      currentReading += 1;
      const voqora = await client();
      await voqora.stop();
    },
  });
}
