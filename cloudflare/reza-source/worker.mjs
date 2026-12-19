// Reza AltStore / SideStore Source & Auto-Update Fallback Worker
// Repository: https://github.com/RegramDev/Regram-ios

const REPO = "RegramDev/Regram-ios";
const GITHUB_API_RELEASES = `https://api.github.com/repos/${REPO}/releases?per_page=15`;
const GITHUB_RELEASES_ATOM = `https://github.com/${REPO}/releases.atom`;
const GITHUB_LATEST_URL = `https://github.com/${REPO}/releases/latest`;
const GITHUB_RAW_ICON =
  `https://raw.githubusercontent.com/${REPO}/master/Reza/RGBranding/AppIcons.xcassets/RGCatFluffyMint.appiconset/RGCatFluffyMint-light.png`;

const RELEASE_TAG_RE = /^v([0-9]+(?:\.[0-9]+){1,3})-b([1-9][0-9]*)$/;
const IPA_FILENAME_RE = /^(Reza|Regram)-([0-9]+(?:\.[0-9]+){1,3})-b([1-9][0-9]*)\.ipa$/;
const SHA256_HEX_RE = /^[0-9a-f]{64}$/;
const MAX_IPA_SIZE = 256 * 1024 * 1024;
const SNAPSHOT_KV_KEY = "releases_snapshot_v1";
const SNAPSHOT_TTL_MS = 10 * 60 * 1000;

const APP_BUNDLE_ID = "app.swiftgram.ios";
const SOURCE_IDENTIFIER = "dev.regram.reza.source";
const TINT_COLOR = "#26A5E4";

const APP_PERMISSIONS = {
  entitlements: [
    { name: "get-task-allow" },
    { name: "com.apple.security.application-groups" },
    { name: "aps-environment" },
    { name: "keychain-access-groups" },
    { name: "com.apple.developer.usernotifications.communication" },
    { name: "com.apple.developer.usernotifications.filtering" },
  ],
  privacy: [
    {
      name: "Camera",
      usageDescription: "We need this so that you can take and share photos and videos.",
    },
    {
      name: "Contacts",
      usageDescription:
        "Reza stores your contacts heavily encrypted in the Telegram cloud to let you connect with your friends across all your devices.",
    },
    {
      name: "FaceID",
      usageDescription: "You can use Face ID to unlock the app.",
    },
    {
      name: "LocationAlways",
      usageDescription:
        "When you send your location to your friends, Reza needs access to show them a map. You also need this to send locations from an Apple Watch.",
    },
    {
      name: "LocationWhenInUse",
      usageDescription:
        "When you send your location to your friends, Reza needs access to show them a map.",
    },
    {
      name: "Microphone",
      usageDescription:
        "We need this so that you can record and share voice messages and videos with sound.",
    },
    {
      name: "Motion",
      usageDescription:
        "When you send your location to your friends, Reza needs access to show them a map.",
    },
    {
      name: "PhotoLibraryAdd",
      usageDescription:
        "We need this so that you can share photos and videos from your photo library.",
    },
    {
      name: "PhotoLibrary",
      usageDescription:
        "We need this so that you can share photos and videos from your photo library.",
    },
    {
      name: "Siri",
      usageDescription: "You can use Siri to send messages.",
    },
    {
      name: "SpeechRecognition",
      usageDescription: "We need this to transcribe audio messages on your request.",
    },
  ],
};

function compareVersions(a, b) {
  const pa = a.version.split(".").map((n) => Number.parseInt(n, 10) || 0);
  const pb = b.version.split(".").map((n) => Number.parseInt(n, 10) || 0);
  const len = Math.max(pa.length, pb.length);
  for (let i = 0; i < len; i++) {
    const va = pa[i] || 0;
    const vb = pb[i] || 0;
    if (va !== vb) return vb - va;
  }
  return b.build - a.build;
}

export function normalizeGitHubRelease(raw) {
  if (!raw || raw.draft || raw.prerelease || typeof raw.tag_name !== "string") {
    return null;
  }
  const tagMatch = RELEASE_TAG_RE.exec(raw.tag_name);
  if (!tagMatch || !Array.isArray(raw.assets)) return null;
  const [, tagVersion, tagBuildStr] = tagMatch;
  const tagBuild = Number.parseInt(tagBuildStr, 10);

  const candidates = raw.assets.filter((asset) => {
    if (!asset || typeof asset.name !== "string") return false;
    const m = IPA_FILENAME_RE.exec(asset.name);
    if (!m) return false;
    return m[2] === tagVersion && Number.parseInt(m[3], 10) === tagBuild;
  });
  if (candidates.length !== 1) return null;

  const asset = candidates[0];
  const digest = typeof asset.digest === "string" ? asset.digest : "";
  if (!digest.startsWith("sha256:")) return null;
  const sha256 = digest.slice(7).toLowerCase();
  if (!SHA256_HEX_RE.test(sha256)) return null;

  const size = Number(asset.size);
  if (!Number.isInteger(size) || size <= 0 || size > MAX_IPA_SIZE) return null;

  const expectedDownloadURL = `https://github.com/${REPO}/releases/download/${raw.tag_name}/${asset.name}`;
  if (asset.browser_download_url !== expectedDownloadURL) return null;

  return {
    tag: raw.tag_name,
    name: typeof raw.name === "string" && raw.name.trim() ? raw.name.trim() : `Reza ${tagVersion} (b${tagBuild})`,
    version: tagVersion,
    build: tagBuild,
    filename: asset.name,
    size,
    sha256,
    publishedAt: typeof raw.published_at === "string" ? raw.published_at : new Date().toISOString(),
    notes: typeof raw.body === "string" ? raw.body.slice(0, 12000) : "",
    githubDownloadURL: expectedDownloadURL,
    releaseURL: `https://github.com/${REPO}/releases/tag/${raw.tag_name}`,
  };
}

function githubHeaders(env, extra = {}) {
  const headers = {
    "User-Agent": "RezaSourceWorker/1.0 (+https://github.com/RegramDev/Regram-ios)",
    Accept: "application/vnd.github+json",
    ...extra,
  };
  if (env && env.GITHUB_TOKEN) {
    headers.Authorization = `Bearer ${env.GITHUB_TOKEN}`;
  }
  return headers;
}

function decodeXmlEntities(str) {
  return str
    .replace(/&lt;/g, "<")
    .replace(/&gt;/g, ">")
    .replace(/&amp;/g, "&")
    .replace(/&quot;/g, '"')
    .replace(/&#39;/g, "'")
    .replace(/&#x([0-9a-fA-F]+);/g, (_, hex) => String.fromCodePoint(Number.parseInt(hex, 16)))
    .replace(/&#([0-9]+);/g, (_, dec) => String.fromCodePoint(Number.parseInt(dec, 10)));
}

function htmlToPlainNotes(html) {
  return decodeXmlEntities(
    html
      .replace(/<\/(p|div|li|h[1-6]|tr)>/gi, "\n")
      .replace(/<br\s*\/?>/gi, "\n")
      .replace(/<li[^>]*>/gi, "• ")
      .replace(/<[^>]+>/g, "")
  )
    .replace(/\n{3,}/g, "\n\n")
    .trim()
    .slice(0, 12000);
}

async function resolveTagAsset(tag, meta = {}) {
  const tagMatch = RELEASE_TAG_RE.exec(tag);
  if (!tagMatch) return null;
  const [, version, buildStr] = tagMatch;
  const build = Number.parseInt(buildStr, 10);

  for (const prefix of ["Reza", "Regram"]) {
    const filename = `${prefix}-${version}-b${build}.ipa`;
    const base = `https://github.com/${REPO}/releases/download/${tag}`;
    const [shaResp, headResp] = await Promise.all([
      fetch(`${base}/${filename}.sha256`, { headers: { "User-Agent": "RezaSourceWorker/1.0" } }),
      fetch(`${base}/${filename}`, { method: "HEAD", headers: { "User-Agent": "RezaSourceWorker/1.0" } }),
    ]);
    if (!shaResp.ok || !headResp.ok) continue;
    const shaText = (await shaResp.text()).trim();
    const hashToken = shaText.split(/\s+/)[0]?.toLowerCase() || "";
    const size = Number.parseInt(headResp.headers.get("content-length") || "0", 10);
    if (!SHA256_HEX_RE.test(hashToken) || !Number.isInteger(size) || size <= 0 || size > MAX_IPA_SIZE) {
      continue;
    }
    return {
      tag,
      name: meta.name || `Reza ${version} (b${build})`,
      version,
      build,
      filename,
      size,
      sha256: hashToken,
      publishedAt:
        meta.publishedAt ||
        (headResp.headers.get("last-modified")
          ? new Date(headResp.headers.get("last-modified")).toISOString()
          : new Date().toISOString()),
      notes: meta.notes || `Reza ${version} (b${build})`,
      githubDownloadURL: `${base}/${filename}`,
      releaseURL: `https://github.com/${REPO}/releases/tag/${tag}`,
    };
  }
  return null;
}

async function fetchReleasesViaAtomFallback(existingSnapshot) {
  const existingByTag = new Map((existingSnapshot?.releases || []).map((r) => [r.tag, r]));
  const atomResp = await fetch(GITHUB_RELEASES_ATOM, {
    headers: { "User-Agent": "RezaSourceWorker/1.0", Accept: "application/atom+xml, application/xml" },
  });
  if (atomResp.ok) {
    const xml = await atomResp.text();
    const entries = [...xml.matchAll(/<entry>([\s\S]*?)<\/entry>/g)].slice(0, 8);
    const parsed = [];
    for (const match of entries) {
      const block = match[1];
      const hrefMatch = /<link[^>]+href="([^"]*\/releases\/tag\/([^"]+))"/i.exec(block);
      if (!hrefMatch) continue;
      const tag = decodeXmlEntities(hrefMatch[2]).trim();
      if (!RELEASE_TAG_RE.test(tag)) continue;
      const titleMatch = /<title[^>]*>([\s\S]*?)<\/title>/i.exec(block);
      const updatedMatch = /<updated[^>]*>([\s\S]*?)<\/updated>/i.exec(block);
      const contentMatch = /<content[^>]*>([\s\S]*?)<\/content>/i.exec(block);
      const name = titleMatch ? decodeXmlEntities(titleMatch[1]).trim() : "";
      const publishedAt = updatedMatch ? decodeXmlEntities(updatedMatch[1]).trim() : "";
      const notes = contentMatch ? htmlToPlainNotes(decodeXmlEntities(contentMatch[1])) : "";

      const cached = existingByTag.get(tag);
      if (cached && cached.sha256 && cached.size > 0) {
        parsed.push({
          ...cached,
          name: name || cached.name,
          publishedAt: publishedAt || cached.publishedAt,
          notes: notes || cached.notes,
        });
      } else {
        const resolved = await resolveTagAsset(tag, { name, publishedAt, notes });
        if (resolved) parsed.push(resolved);
      }
    }
    if (parsed.length > 0) {
      return parsed.sort(compareVersions);
    }
  }

  const latestResp = await fetch(GITHUB_LATEST_URL, {
    redirect: "manual",
    headers: { "User-Agent": "RezaSourceWorker/1.0" },
  });
  const location = latestResp.headers.get("location") || "";
  const tagIdx = location.lastIndexOf("/releases/tag/");
  if (tagIdx === -1) return [];
  const tag = location.slice(tagIdx + "/releases/tag/".length).split(/[?#]/)[0];
  const resolved = await resolveTagAsset(tag);
  return resolved ? [resolved] : [];
}

async function syncReleases(env, existingSnapshot) {
  const now = Date.now();
  const extraHeaders = {};
  if (existingSnapshot?.etag) {
    extraHeaders["If-None-Match"] = existingSnapshot.etag;
  }

  let apiResp;
  try {
    apiResp = await fetch(GITHUB_API_RELEASES, {
      headers: githubHeaders(env, extraHeaders),
    });
  } catch (err) {
    apiResp = null;
  }

  if (apiResp && apiResp.status === 304 && existingSnapshot?.releases?.length) {
    const refreshed = {
      ...existingSnapshot,
      syncedAt: new Date(now).toISOString(),
      syncedAtMs: now,
      source: "github-api-304",
    };
    if (env.REZA_SOURCE_KV) {
      await env.REZA_SOURCE_KV.put(SNAPSHOT_KV_KEY, JSON.stringify(refreshed));
    }
    return refreshed;
  }

  if (apiResp && apiResp.ok) {
    const rawList = await apiResp.json();
    const releases = Array.isArray(rawList)
      ? rawList.map(normalizeGitHubRelease).filter(Boolean).sort(compareVersions)
      : [];
    if (releases.length > 0) {
      const snapshot = {
        etag: apiResp.headers.get("etag") || null,
        syncedAt: new Date(now).toISOString(),
        syncedAtMs: now,
        source: "github-api",
        releases,
      };
      if (env.REZA_SOURCE_KV) {
        await env.REZA_SOURCE_KV.put(SNAPSHOT_KV_KEY, JSON.stringify(snapshot));
      }
      return snapshot;
    }
  }

  // Fallback to GitHub Atom feed + .sha256 assets if API is rate-limited
  try {
    const fallbackReleases = await fetchReleasesViaAtomFallback(existingSnapshot);
    if (fallbackReleases.length > 0) {
      const byTag = new Map((existingSnapshot?.releases || []).map((r) => [r.tag, r]));
      for (const rel of fallbackReleases) byTag.set(rel.tag, rel);
      const merged = [...byTag.values()].sort(compareVersions);
      const snapshot = {
        etag: existingSnapshot?.etag || null,
        syncedAt: new Date(now).toISOString(),
        syncedAtMs: now,
        source: "github-atom-fallback",
        releases: merged.slice(0, 15),
      };
      if (env.REZA_SOURCE_KV) {
        await env.REZA_SOURCE_KV.put(SNAPSHOT_KV_KEY, JSON.stringify(snapshot));
      }
      return snapshot;
    }
  } catch {
    // Fall through to stale snapshot if available.
  }

  if (existingSnapshot?.releases?.length) {
    return { ...existingSnapshot, stale: true };
  }
  return null;
}

async function getSnapshot(env, ctx, forceRefresh = false) {
  let existing = null;
  if (env.REZA_SOURCE_KV) {
    try {
      existing = await env.REZA_SOURCE_KV.get(SNAPSHOT_KV_KEY, { type: "json" });
    } catch {
      existing = null;
    }
  }

  const age = existing?.syncedAtMs ? Date.now() - existing.syncedAtMs : Number.POSITIVE_INFINITY;
  if (!forceRefresh && existing?.releases?.length && age < SNAPSHOT_TTL_MS) {
    return existing;
  }

  if (!forceRefresh && existing?.releases?.length) {
    if (ctx && typeof ctx.waitUntil === "function") {
      ctx.waitUntil(syncReleases(env, existing));
    }
    return existing;
  }

  return syncReleases(env, existing);
}

export function buildAltStoreSource(snapshot, origin) {
  const iconURL = `${origin}/assets/icon.png`;
  const versions = snapshot.releases.map((rel) => ({
    version: rel.version,
    buildVersion: String(rel.build),
    date: rel.publishedAt,
    localizedDescription: rel.notes || `Reza ${rel.version} (b${rel.build})`,
    downloadURL: `${origin}/download/${rel.tag}/${rel.filename}`,
    size: rel.size,
    sha256: rel.sha256,
    minOSVersion: "15.0",
  }));

  const latest = versions[0];
  const news = snapshot.releases.slice(0, 5).map((rel) => {
    const firstLine = (rel.notes || "")
      .split(/\r?\n/)
      .map((l) => l.replace(/^#+\s*/, "").replace(/^[-*]\s*/, "").trim())
      .find((l) => l.length > 0);
    return {
      title: rel.name,
      identifier: `reza-${rel.tag.toLowerCase()}`,
      caption: (firstLine || `Reza ${rel.version} (b${rel.build}) 现已发布`).slice(0, 180),
      date: rel.publishedAt,
      tintColor: TINT_COLOR,
      appID: APP_BUNDLE_ID,
      url: rel.releaseURL,
      notify: false,
    };
  });

  return {
    name: "Reza",
    identifier: SOURCE_IDENTIFIER,
    subtitle: "基于 Telegram iOS 的开源增强客户端",
    description:
      "Reza 官方 AltStore / SideStore 软件源，自动同步 GitHub Releases 正式版。内置 ReSieve 端侧广告过滤、隐私防撤回、多引擎 AI 翻译与语音识别、深度外观定制与应用内更新。",
    iconURL,
    website: `https://github.com/${REPO}`,
    tintColor: TINT_COLOR,
    featuredApps: [APP_BUNDLE_ID],
    apps: [
      {
        name: "Reza",
        bundleIdentifier: APP_BUNDLE_ID,
        developerName: "RegramDev",
        subtitle: "端侧广告过滤 · 隐私防撤回 · AI 翻译 · 深度定制",
        localizedDescription:
          "Reza 是基于 Telegram iOS 源码维护的开源第三方客户端。\n\n核心特性：\n• ReSieve 端侧语义广告过滤与关键词/正则规则\n• 全局与单会话防撤回、撤回记录、编辑历史与幽灵模式\n• 多后端 AI 翻译、消息总结与语音转文字\n• 深度外观与底栏定制、多字体导入与可控 DNS/DoH 网络策略\n• 应用内自动更新（支持证书本地重签与 TrollStore）",
        iconURL,
        tintColor: TINT_COLOR,
        category: "social",
        // Legacy top-level fields kept for compatibility with older AltStore/SideStore/Feather clients
        version: latest.version,
        versionDate: latest.date,
        versionDescription: latest.localizedDescription,
        downloadURL: latest.downloadURL,
        size: latest.size,
        versions,
        appPermissions: APP_PERMISSIONS,
      },
    ],
    news,
  };
}

export function buildUpdateFallbackPayload(snapshot, origin) {
  const latest = snapshot.releases[0];
  return {
    tag_name: latest.tag,
    name: latest.name,
    draft: false,
    prerelease: false,
    published_at: latest.publishedAt,
    body: latest.notes,
    assets: [
      {
        name: latest.filename,
        size: latest.size,
        digest: `sha256:${latest.sha256}`,
        browser_download_url: latest.githubDownloadURL,
        fallback_download_url: `${origin}/download/${latest.tag}/${latest.filename}`,
      },
    ],
    synced_at: snapshot.syncedAt,
    source: snapshot.source,
  };
}

function validateDownloadParams(tag, filename) {
  const tagMatch = RELEASE_TAG_RE.exec(tag);
  const fileMatch = IPA_FILENAME_RE.exec(filename);
  if (!tagMatch || !fileMatch) return false;
  return tagMatch[1] === fileMatch[2] && tagMatch[2] === fileMatch[3];
}

async function handleDownload(request, tag, filename) {
  if (!validateDownloadParams(tag, filename)) {
    return new Response("Invalid release path", { status: 400 });
  }
  const upstreamURL = `https://github.com/${REPO}/releases/download/${tag}/${filename}`;
  const reqHeaders = new Headers({
    "User-Agent": "RezaSourceWorker/1.0",
  });
  const range = request.headers.get("range");
  if (range) reqHeaders.set("Range", range);
  const ifRange = request.headers.get("if-range");
  if (ifRange) reqHeaders.set("If-Range", ifRange);

  const upstream = await fetch(upstreamURL, {
    method: request.method === "HEAD" ? "HEAD" : "GET",
    headers: reqHeaders,
    redirect: "follow",
  });

  if (!upstream.ok && upstream.status !== 206) {
    return new Response("Release asset unavailable", { status: upstream.status === 404 ? 404 : 502 });
  }

  const headers = new Headers();
  headers.set("Content-Type", "application/octet-stream");
  headers.set("Content-Disposition", `attachment; filename="${filename}"`);
  headers.set("Cache-Control", "public, max-age=86400, immutable");
  headers.set("X-Content-Type-Options", "nosniff");
  headers.set("Accept-Ranges", upstream.headers.get("accept-ranges") || "bytes");
  for (const key of ["content-length", "content-range", "etag", "last-modified"]) {
    const value = upstream.headers.get(key);
    if (value) headers.set(key, value);
  }

  return new Response(request.method === "HEAD" ? null : upstream.body, {
    status: upstream.status,
    headers,
  });
}

async function handleIcon(request) {
  const upstream = await fetch(GITHUB_RAW_ICON, {
    method: request.method === "HEAD" ? "HEAD" : "GET",
    headers: { "User-Agent": "RezaSourceWorker/1.0" },
    cf: { cacheTtl: 86400, cacheEverything: true },
  });
  if (!upstream.ok) {
    return new Response("Icon unavailable", { status: 502 });
  }
  const headers = new Headers({
    "Content-Type": "image/png",
    "Cache-Control": "public, max-age=86400",
    "Access-Control-Allow-Origin": "*",
  });
  const len = upstream.headers.get("content-length");
  if (len) headers.set("Content-Length", len);
  return new Response(request.method === "HEAD" ? null : upstream.body, {
    status: 200,
    headers,
  });
}

function renderLandingHTML(snapshot, origin) {
  const latest = snapshot?.releases?.[0];
  const sourceURL = `${origin}/source.json`;
  const encodedSource = encodeURIComponent(sourceURL);
  const versionText = latest ? `${latest.version} (b${latest.build})` : "同步中";
  const sizeMB = latest ? `${(latest.size / (1024 * 1024)).toFixed(1)} MB` : "-";
  const sha = latest ? latest.sha256 : "-";
  const published = latest ? latest.publishedAt.slice(0, 10) : "-";

  return `<!doctype html>
<html lang="zh-CN">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width,initial-scale=1" />
  <title>Reza — AltStore / SideStore 软件源</title>
  <style>
    :root { color-scheme: light dark; --accent: #26A5E4; --bg: #f6f8fa; --card: #ffffff; --fg: #111827; --muted: #6b7280; --border: #e5e7eb; }
    @media (prefers-color-scheme: dark) { :root { --bg: #0f1115; --card: #171b22; --fg: #f3f4f6; --muted: #9ca3af; --border: #2a313d; } }
    * { box-sizing: border-box; }
    body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", sans-serif; background: var(--bg); color: var(--fg); line-height: 1.55; padding: 28px 16px; }
    .card { max-width: 560px; margin: 0 auto; background: var(--card); border: 1px solid var(--border); border-radius: 20px; padding: 28px; box-shadow: 0 10px 30px rgba(0,0,0,.06); }
    .head { display: flex; align-items: center; gap: 16px; margin-bottom: 18px; }
    .head img { width: 72px; height: 72px; border-radius: 16px; }
    h1 { margin: 0; font-size: 24px; }
    .sub { color: var(--muted); font-size: 14px; margin: 4px 0 0; }
    .meta { display: grid; grid-template-columns: repeat(3, 1fr); gap: 10px; margin: 18px 0; padding: 12px; border-radius: 12px; background: var(--bg); font-size: 13px; }
    .meta strong { display: block; font-size: 14px; margin-top: 2px; }
    .btns { display: grid; gap: 10px; margin: 18px 0; }
    a.btn { display: block; text-align: center; text-decoration: none; padding: 12px 16px; border-radius: 12px; font-weight: 600; font-size: 15px; }
    a.primary { background: var(--accent); color: #fff; }
    a.secondary { background: var(--bg); color: var(--fg); border: 1px solid var(--border); }
    .code { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 12px; background: var(--bg); padding: 10px 12px; border-radius: 10px; word-break: break-all; border: 1px solid var(--border); }
    .foot { margin-top: 16px; color: var(--muted); font-size: 12px; }
    .foot a { color: var(--accent); text-decoration: none; }
  </style>
</head>
<body>
  <main class="card">
    <div class="head">
      <img src="/assets/icon.png" alt="Reza" />
      <div>
        <h1>Reza 官方软件源</h1>
        <p class="sub">AltStore / SideStore 源 · 自动更新兜底镜像</p>
      </div>
    </div>
    <div class="meta">
      <div>最新版本<strong>${versionText}</strong></div>
      <div>包体大小<strong>${sizeMB}</strong></div>
      <div>发布日期<strong>${published}</strong></div>
    </div>
    <div class="btns">
      <a class="btn primary" href="altstore://source?url=${encodedSource}">一键添加到 AltStore</a>
      <a class="btn secondary" href="sidestore://source?url=${encodedSource}">一键添加到 SideStore</a>
      <a class="btn secondary" href="/download/latest">下载最新 IPA</a>
    </div>
    <p class="sub" style="margin-bottom:6px">源地址（AltStore / SideStore / Feather）</p>
    <div class="code">${sourceURL}</div>
    <p class="sub" style="margin:12px 0 6px">最新包 SHA-256</p>
    <div class="code">${sha}</div>
    <p class="foot">
      JSON 端点：<a href="/source.json">/source.json</a> · <a href="/update/latest.json">/update/latest.json</a> · <a href="/health">/health</a><br />
      开源仓库：<a href="https://github.com/${REPO}">github.com/${REPO}</a>
    </p>
  </main>
</body>
</html>`;
}

function jsonResponse(data, status = 200, cacheControl = "public, max-age=300, stale-while-revalidate=3600") {
  return new Response(JSON.stringify(data, null, 2), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": cacheControl,
      "Access-Control-Allow-Origin": "*",
      "X-Content-Type-Options": "nosniff",
    },
  });
}

export default {
  async fetch(request, env, ctx) {
    if (request.method === "OPTIONS") {
      return new Response(null, {
        status: 204,
        headers: {
          "Access-Control-Allow-Origin": "*",
          "Access-Control-Allow-Methods": "GET, HEAD, OPTIONS",
          "Access-Control-Max-Age": "86400",
        },
      });
    }

    if (request.method !== "GET" && request.method !== "HEAD") {
      return new Response("Method Not Allowed", { status: 405 });
    }

    const url = new URL(request.url);
    const path = url.pathname;
    const origin = url.origin;

    if (path === "/assets/icon.png") {
      return handleIcon(request);
    }

    if (path === "/download/latest") {
      const snapshot = await getSnapshot(env, ctx);
      const latest = snapshot?.releases?.[0];
      if (!latest) return new Response("No release available", { status: 503 });
      return Response.redirect(`${origin}/download/${latest.tag}/${latest.filename}`, 302);
    }

    if (path.startsWith("/download/")) {
      const parts = path.slice("/download/".length).split("/");
      if (parts.length !== 2) return new Response("Not Found", { status: 404 });
      return handleDownload(request, parts[0], parts[1]);
    }

    const snapshot = await getSnapshot(env, ctx);

    if (path === "/health") {
      return jsonResponse(
        {
          ok: Boolean(snapshot?.releases?.length),
          latestTag: snapshot?.releases?.[0]?.tag || null,
          releaseCount: snapshot?.releases?.length || 0,
          syncedAt: snapshot?.syncedAt || null,
          source: snapshot?.source || null,
          stale: Boolean(snapshot?.stale),
        },
        snapshot?.releases?.length ? 200 : 503,
        "no-store"
      );
    }

    if (!snapshot || !snapshot.releases?.length) {
      return jsonResponse({ error: "Release metadata temporarily unavailable" }, 503, "no-store");
    }

    if (path === "/source.json" || path === "/altstore.json") {
      const payload = buildAltStoreSource(snapshot, origin);
      return jsonResponse(payload);
    }

    if (path === "/update/latest.json") {
      const payload = buildUpdateFallbackPayload(snapshot, origin);
      return jsonResponse(payload, 200, "public, max-age=120, stale-while-revalidate=1800");
    }

    if (path === "/" || path === "/index.html") {
      return new Response(request.method === "HEAD" ? null : renderLandingHTML(snapshot, origin), {
        status: 200,
        headers: {
          "Content-Type": "text/html; charset=utf-8",
          "Cache-Control": "public, max-age=300",
        },
      });
    }

    return new Response("Not Found", { status: 404 });
  },

  async scheduled(_controller, env, ctx) {
    let existing = null;
    if (env.REZA_SOURCE_KV) {
      try {
        existing = await env.REZA_SOURCE_KV.get(SNAPSHOT_KV_KEY, { type: "json" });
      } catch {
        existing = null;
      }
    }
    ctx.waitUntil(syncReleases(env, existing));
  },
};
