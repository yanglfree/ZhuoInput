const DOWNLOAD_PREFIX = "/downloads/";

const MIME_BY_EXT = {
  dmg: {
    contentType: "application/x-apple-diskimage",
    disposition: "attachment",
    cacheControl: "public, max-age=31536000, immutable",
  },
  pkg: {
    contentType: "application/octet-stream",
    disposition: "attachment",
    cacheControl: "public, max-age=31536000, immutable",
  },
  exe: {
    contentType: "application/vnd.microsoft.portable-executable",
    disposition: "attachment",
    cacheControl: "public, max-age=31536000, immutable",
  },
  apk: {
    contentType: "application/vnd.android.package-archive",
    disposition: "attachment",
    cacheControl: "public, max-age=31536000, immutable",
  },
  txt: {
    contentType: "text/plain; charset=utf-8",
    disposition: "inline",
    cacheControl: "public, max-age=300",
  },
};

function resolveFileMetadata(filename) {
  const dot = filename.lastIndexOf(".");
  const ext = dot >= 0 ? filename.slice(dot + 1).toLowerCase() : "";
  return (
    MIME_BY_EXT[ext] || {
      contentType: "application/octet-stream",
      disposition: "attachment",
      cacheControl: "public, max-age=3600",
    }
  );
}

function parseSingleByteRange(rangeHeader, totalSize) {
  if (!rangeHeader) return { kind: "none" };
  const match = /^bytes=(\d*)-(\d*)$/i.exec(rangeHeader.trim());
  if (!match) return { kind: "invalid" };

  const startRaw = match[1];
  const endRaw = match[2];
  if (!startRaw && !endRaw) return { kind: "invalid" };
  if (totalSize === 0) return { kind: "unsatisfiable" };

  let start;
  let end;
  if (!startRaw) {
    const suffix = Number(endRaw);
    if (!Number.isSafeInteger(suffix) || suffix <= 0) {
      return { kind: "unsatisfiable" };
    }
    const clampedSuffix = Math.min(suffix, totalSize);
    start = totalSize - clampedSuffix;
    end = totalSize - 1;
  } else {
    start = Number(startRaw);
    end = endRaw ? Number(endRaw) : totalSize - 1;
    if (
      !Number.isSafeInteger(start) ||
      !Number.isSafeInteger(end) ||
      start < 0 ||
      start >= totalSize ||
      end < start
    ) {
      return { kind: "unsatisfiable" };
    }
    end = Math.min(end, totalSize - 1);
  }

  return {
    kind: "valid",
    start,
    end,
    length: end - start + 1,
  };
}

function buildDownloadHeaders(filename, obj, overrideLength) {
  const meta = resolveFileMetadata(filename);
  const headers = new Headers();
  if (obj.writeHttpMetadata) {
    obj.writeHttpMetadata(headers);
  }
  headers.set("Content-Type", meta.contentType);
  headers.set("Content-Disposition", `${meta.disposition}; filename="${filename}"`);
  headers.set("Cache-Control", meta.cacheControl);
  headers.set("Accept-Ranges", "bytes");
  headers.set("X-Content-Type-Options", "nosniff");
  if (obj.httpEtag) {
    headers.set("ETag", obj.httpEtag);
  }
  headers.set("Content-Length", String(overrideLength ?? obj.size));
  return headers;
}

async function handleDownload(request, env, pathname) {
  if (request.method === "OPTIONS") {
    return new Response(null, {
      status: 204,
      headers: {
        Allow: "GET, HEAD, OPTIONS",
        "Accept-Ranges": "bytes",
      },
    });
  }

  if (request.method !== "GET" && request.method !== "HEAD") {
    return new Response("Method Not Allowed", {
      status: 405,
      headers: { Allow: "GET, HEAD, OPTIONS" },
    });
  }

  let filename;
  try {
    filename = decodeURIComponent(pathname.slice(DOWNLOAD_PREFIX.length));
  } catch {
    return new Response("Bad Request", { status: 400 });
  }

  if (
    !filename ||
    filename.includes("/") ||
    filename.includes("\\") ||
    filename.includes("..") ||
    filename.includes("\0") ||
    !/^[A-Za-z0-9._-]+$/.test(filename)
  ) {
    return new Response("Not Found", { status: 404 });
  }

  const key = `downloads/${filename}`;

  if (request.method === "HEAD") {
    const headObj = await env.DOWNLOADS_BUCKET.head(key);
    if (!headObj) {
      return new Response("Not Found", { status: 404 });
    }
    const headers = buildDownloadHeaders(filename, headObj);
    return new Response(null, { status: 200, headers });
  }

  const rangeHeader = request.headers.get("Range");
  if (rangeHeader) {
    const headObj = await env.DOWNLOADS_BUCKET.head(key);
    if (!headObj) {
      return new Response("Not Found", { status: 404 });
    }

    const parsed = parseSingleByteRange(rangeHeader, headObj.size);
    if (parsed.kind === "unsatisfiable") {
      return new Response("Range Not Satisfiable", {
        status: 416,
        headers: {
          "Content-Range": `bytes */${headObj.size}`,
          "Accept-Ranges": "bytes",
        },
      });
    }

    if (parsed.kind === "valid") {
      const rangedObj = await env.DOWNLOADS_BUCKET.get(key, {
        range: { offset: parsed.start, length: parsed.length },
      });
      if (!rangedObj) {
        return new Response("Not Found", { status: 404 });
      }
      const headers = buildDownloadHeaders(filename, rangedObj, parsed.length);
      headers.set("Content-Range", `bytes ${parsed.start}-${parsed.end}/${headObj.size}`);
      return new Response(rangedObj.body, { status: 206, headers });
    }
  }

  const obj = await env.DOWNLOADS_BUCKET.get(key);
  if (!obj) {
    return new Response("Not Found", { status: 404 });
  }

  const headers = buildDownloadHeaders(filename, obj);
  return new Response(obj.body, { status: 200, headers });
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.pathname.startsWith(DOWNLOAD_PREFIX)) {
      return handleDownload(request, env, url.pathname);
    }
    return env.ASSETS.fetch(request);
  },
};
