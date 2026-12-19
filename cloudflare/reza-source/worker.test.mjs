import test from "node:test";
import assert from "node:assert/strict";
import worker, {
  normalizeGitHubRelease,
  buildAltStoreSource,
  buildUpdateFallbackPayload,
} from "./worker.mjs";

const HASH = "a".repeat(64);

function makeRawRelease(overrides = {}) {
  return {
    tag_name: "v13.5-b34672",
    name: "Reza 13.5 (b34672)",
    draft: false,
    prerelease: false,
    published_at: "2026-12-14T11:45:29Z",
    body: "Fix bugs and improve ReSieve",
    assets: [
      {
        name: "Reza-13.5-b34672.ipa",
        size: 133504751,
        digest: `sha256:${HASH}`,
        browser_download_url:
          "https://github.com/RegramDev/Regram-ios/releases/download/v13.5-b34672/Reza-13.5-b34672.ipa",
      },
      {
        name: "Reza-13.5-b34672.ipa.sha256",
        size: 87,
        digest: `sha256:${"b".repeat(64)}`,
        browser_download_url:
          "https://github.com/RegramDev/Regram-ios/releases/download/v13.5-b34672/Reza-13.5-b34672.ipa.sha256",
      },
    ],
    ...overrides,
  };
}

test("normalizeGitHubRelease validates tag, filename, sha256, and rejects drafts/prereleases", () => {
  const rel = normalizeGitHubRelease(makeRawRelease());
  assert.equal(rel.tag, "v13.5-b34672");
  assert.equal(rel.version, "13.5");
  assert.equal(rel.build, 34672);
  assert.equal(rel.sha256, HASH);
  assert.equal(rel.size, 133504751);

  assert.equal(normalizeGitHubRelease(makeRawRelease({ draft: true })), null);
  assert.equal(normalizeGitHubRelease(makeRawRelease({ prerelease: true })), null);
  assert.equal(normalizeGitHubRelease(makeRawRelease({ tag_name: "v13.5-b99999" })), null);
});

test("buildAltStoreSource and buildUpdateFallbackPayload emit valid schemas", () => {
  const rel = normalizeGitHubRelease(makeRawRelease());
  const snapshot = {
    etag: '"abc"',
    syncedAt: "2026-12-19T00:00:00Z",
    syncedAtMs: Date.now(),
    source: "github-api",
    releases: [rel],
  };

  const alt = buildAltStoreSource(snapshot, "https://reza.vki.im");
  assert.equal(alt.identifier, "dev.regram.reza.source");
  assert.equal(alt.apps.length, 1);
  assert.equal(alt.apps[0].bundleIdentifier, "app.swiftgram.ios");
  assert.equal(alt.apps[0].versions[0].version, "13.5");
  assert.equal(alt.apps[0].versions[0].buildVersion, "34672");
  assert.equal(alt.apps[0].versions[0].sha256, HASH);
  assert.equal(
    alt.apps[0].versions[0].downloadURL,
    "https://reza.vki.im/download/v13.5-b34672/Reza-13.5-b34672.ipa"
  );
  assert.ok(Array.isArray(alt.apps[0].appPermissions.entitlements));
  assert.ok(Array.isArray(alt.apps[0].appPermissions.privacy));

  const fallback = buildUpdateFallbackPayload(snapshot, "https://reza.vki.im");
  assert.equal(fallback.tag_name, "v13.5-b34672");
  assert.equal(fallback.assets[0].digest, `sha256:${HASH}`);
  assert.equal(
    fallback.assets[0].browser_download_url,
    "https://github.com/RegramDev/Regram-ios/releases/download/v13.5-b34672/Reza-13.5-b34672.ipa"
  );
  assert.equal(
    fallback.assets[0].fallback_download_url,
    "https://reza.vki.im/download/v13.5-b34672/Reza-13.5-b34672.ipa"
  );
});

test("worker serves cached snapshot and rejects invalid download paths", async () => {
  const rel = normalizeGitHubRelease(makeRawRelease());
  const snapshot = {
    syncedAt: "2026-12-19T00:00:00Z",
    syncedAtMs: Date.now(),
    source: "github-api",
    releases: [rel],
  };
  const env = {
    REZA_SOURCE_KV: {
      async get() {
        return snapshot;
      },
      async put() {},
    },
  };

  const badDownload = await worker.fetch(
    new Request("https://reza.vki.im/download/v13.5-b34672/evil.ipa"),
    env,
    { waitUntil() {} }
  );
  assert.equal(badDownload.status, 400);

  const srcResp = await worker.fetch(
    new Request("https://reza.vki.im/source.json"),
    env,
    { waitUntil() {} }
  );
  assert.equal(srcResp.status, 200);
  const srcJson = await srcResp.json();
  assert.equal(srcJson.apps[0].versions[0].buildVersion, "34672");

  const updResp = await worker.fetch(
    new Request("https://reza.vki.im/update/latest.json"),
    env,
    { waitUntil() {} }
  );
  assert.equal(updResp.status, 200);
  const updJson = await updResp.json();
  assert.equal(updJson.tag_name, "v13.5-b34672");
});
