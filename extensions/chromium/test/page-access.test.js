import assert from "node:assert/strict";
import { test } from "node:test";

import { ErrorCode } from "../src/errors.js";
import { createPageAccess } from "../src/page-access.js";

function scriptingWith(results) {
	const targets = [];
	return {
		targets,
		executeScript: async ({ target, files }) => {
			targets.push(target);
			return files ? [] : results.map((result) => ({ result }));
		},
	};
}

function failingWith(message) {
	return {
		executeScript: async () => {
			throw new Error(message);
		},
	};
}

test("finds a selection made inside a frame", async () => {
	const scripting = scriptingWith(["", null, "framed words"]);
	assert.equal(await createPageAccess(scripting).selection(7), "framed words");
	assert.deepEqual(
		scripting.targets,
		Array(2).fill({ tabId: 7, allFrames: true }),
	);
});

test("reads page text from the top frame only", async () => {
	const scripting = scriptingWith(["article"]);
	assert.equal(await createPageAccess(scripting).pageText(7), "article");
	assert.deepEqual(scripting.targets, Array(2).fill({ tabId: 7 }));
});

test("tells a closed or replaced page apart from a restricted one", async () => {
	for (const [message, code] of [
		["No tab with id: 7.", ErrorCode.pageChanged],
		["Frame with ID 0 was removed.", ErrorCode.pageChanged],
		["Cannot access a chrome:// URL", ErrorCode.restrictedPage],
		["The extensions gallery cannot be scripted.", ErrorCode.restrictedPage],
	]) {
		await assert.rejects(createPageAccess(failingWith(message)).pageText(7), {
			code,
		});
	}
});
