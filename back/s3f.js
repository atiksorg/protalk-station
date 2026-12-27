const S3F_ENDPOINT = process.env.PROTALK_S3F_URL || "https://file.pro-talk.ru/s3f";

/**
 * Загружает сгенерированный файл конфигурации `.protalk` в хранилище file.pro-talk.ru/s3f
 * с заданным TTL (по умолчанию 24h).
 */
export async function uploadConfigToS3f(filename, contentString, ttl = "24h") {
  try {
    const form = new FormData();
    const blob = new Blob([contentString], { type: "application/json" });
    form.append("file", blob, filename);
    form.append("ttl", ttl);

    const response = await fetch(S3F_ENDPOINT, {
      method: "POST",
      body: form,
      signal: AbortSignal.timeout(8000),
    });

    if (!response.ok) {
      return null;
    }

    const data = await response.json();
    if (!data?.url || typeof data.url !== "string" || !data.url.startsWith("https://")) {
      return null;
    }

    return {
      url: data.url,
      storage: data.storage || "",
      key: data.key || "",
      expiresHuman: data.expires_human || "",
      ttlSeconds: Number(data.ttl_seconds || 86400),
    };
  } catch {
    return null;
  }
}
