<script>
  import { onDestroy } from "svelte";
  import {
    completeInstall,
    detectClientOs,
    fetchInstallStatus,
    getInstallerDownloadUrl,
    prepareBotInstall,
  } from "../lib/api.js";
  import { t } from "../lib/i18n.js";

  let { locale, bot, onClose, onInstalled, onNotify } = $props();

  let wakeWord = $state("protalk");
  let selectedOs = $state(detectClientOs());
  let preparing = $state(false);
  let error = $state("");
  let session = $state(null);
  let status = $state("pending");
  let launching = $state(false);
  let showFallback = $state(false);
  let speakerModel = $state("Яндекс Станция");
  let confirming = $state(false);

  let pollTimer = null;
  let detectTimer = null;

  const osOptions = [
    { id: "windows", key: "osWindows" },
    { id: "macos", key: "osMacos" },
    { id: "linux", key: "osLinux" },
  ];

  function clearTimers() {
    if (pollTimer) {
      clearInterval(pollTimer);
      pollTimer = null;
    }
    if (detectTimer) {
      clearTimeout(detectTimer);
      detectTimer = null;
    }
  }

  onDestroy(clearTimers);

  async function buildInstallSession() {
    if (!bot) return;
    clearTimers();
    preparing = true;
    error = "";
    showFallback = false;
    status = "pending";
    try {
      const prepared = await prepareBotInstall({
        botId: bot.bot_id,
        deviceType: "yandex",
        wakeWord: wakeWord.trim() || "protalk",
        locale,
      });
      session = prepared;
      status = prepared.status || "pending";
      startPolling(prepared.installToken);
    } catch (err) {
      error = err?.message || "Failed to prepare installation";
    } finally {
      preparing = false;
    }
  }

  function startPolling(token) {
    if (!token) return;
    pollTimer = setInterval(async () => {
      try {
        const res = await fetchInstallStatus(token);
        status = res.status;
        if (res.status === "installed") {
          clearTimers();
          onNotify?.(t(locale, "toastBound"));
          onInstalled?.();
        } else if (res.status === "expired") {
          clearTimers();
        }
      } catch {
        // Игнорируем единичные сетевые сбои при фоновом опросе
      }
    }, 3000);
  }

  $effect(() => {
    if (bot) {
      void buildInstallSession();
    } else {
      clearTimers();
      session = null;
    }
  });

  function launchDeepLink() {
    if (!session?.deepLink) return;
    launching = true;
    let appOpened = false;

    const markOpened = () => {
      if (document.hidden) {
        appOpened = true;
        launching = false;
        cleanup();
      }
    };
    const onBlur = () => {
      appOpened = true;
      launching = false;
      cleanup();
    };
    const cleanup = () => {
      document.removeEventListener("visibilitychange", markOpened);
      window.removeEventListener("blur", onBlur);
      if (detectTimer) {
        clearTimeout(detectTimer);
        detectTimer = null;
      }
    };

    document.addEventListener("visibilitychange", markOpened);
    window.addEventListener("blur", onBlur);

    // Используем скрытый iframe / ссылку для запуска URI-схемы protalk-station:// без ухода со страницы
    const anchor = document.createElement("a");
    anchor.href = session.deepLink;
    document.body.appendChild(anchor);
    anchor.click();
    anchor.remove();

    detectTimer = setTimeout(() => {
      cleanup();
      launching = false;
      if (!appOpened) {
        showFallback = true;
      }
    }, 2200);
  }

  function downloadConfigFile() {
    if (!session?.configDownloadUrl) return;
    const link = document.createElement("a");
    link.href = session.configDownloadUrl;
    link.download = session.filename || "bot.protalk";
    document.body.appendChild(link);
    link.click();
    link.remove();
    onNotify?.(t(locale, "toastConfigDownloaded"));
  }

  function notifyInstallerDownload() {
    onNotify?.(t(locale, "toastInstallerDownloaded"));
  }

  async function confirmManualInstall() {
    if (!session?.installToken || confirming) return;
    confirming = true;
    try {
      await completeInstall({
        token: session.installToken,
        deviceModel: speakerModel.trim() || "Яндекс Станция",
        deviceName: bot?.name || "Яндекс Станция",
      });
      status = "installed";
      clearTimers();
      onNotify?.(t(locale, "toastBound"));
      await onInstalled?.();
    } catch (err) {
      error = err?.message || "Failed to save binding";
    } finally {
      confirming = false;
    }
  }

  let statusLabel = $derived.by(() => {
    if (status === "claimed") return t(locale, "wizardStatusClaimed");
    if (status === "installed") return t(locale, "wizardStatusInstalled");
    if (status === "expired") return t(locale, "wizardStatusExpired");
    return t(locale, "wizardStatusPending");
  });

  function handleKeydown(event) {
    if (bot && event.key === "Escape") {
      onClose();
    }
  }
</script>

<svelte:window onkeydown={handleKeydown} />

{#if bot}
  <div
    class="overlay"
    role="dialog"
    aria-modal="true"
    aria-label={t(locale, "wizardTitle")}
    tabindex="-1"
    onclick={(event) => {
      if (event.target === event.currentTarget) onClose();
    }}
    onkeydown={(event) => {
      if (event.key === "Escape") onClose();
    }}
  >
    <div class="wizard-modal">
      <header class="wizard-head">
        <div>
          <h2>{t(locale, "wizardTitle")}</h2>
          <p class="wizard-bot-sub">{bot.name} <span class="mono">#{bot.bot_id}</span></p>
        </div>
        <button type="button" class="close-btn" aria-label={t(locale, "authClose")} onclick={onClose}>
          ✕
        </button>
      </header>

      <div class="wizard-body">
        <div class="config-row">
          <label class="field">
            <span>{t(locale, "wizardDeviceLabel")}</span>
            <input type="text" value={t(locale, "yandexName")} readonly />
          </label>
          <label class="field">
            <span>{t(locale, "wizardWakeLabel")}</span>
            <input
              type="text"
              maxlength="32"
              bind:value={wakeWord}
              onchange={() => void buildInstallSession()}
            />
          </label>
        </div>

        {#if preparing}
          <div class="loading-row">
            <div class="spinner" aria-hidden="true"></div>
            <span>{t(locale, "wizardPreparing")}</span>
          </div>
        {:else if error}
          <div class="err-box" role="alert">
            <span>{error}</span>
            <button type="button" class="btn btn-sm" onclick={buildInstallSession}>
              {t(locale, "cabinetRetry")}
            </button>
          </div>
        {:else if session}
          <div class="status-strip" data-status={status}>
            <span class="status-dot" aria-hidden="true"></span>
            <span class="status-text">{statusLabel}</span>
            {#if status === "expired"}
              <button type="button" class="btn btn-sm" onclick={buildInstallSession}>
                {t(locale, "wizardRegenerate")}
              </button>
            {/if}
          </div>

          <div class="primary-action">
            <button
              type="button"
              class="btn btn-primary full-btn"
              disabled={launching || status === "expired"}
              onclick={launchDeepLink}
            >
              {launching ? t(locale, "wizardOpeningHint") : t(locale, "wizardOpenApp")}
            </button>

            <div class="secondary-actions">
              <button type="button" class="btn btn-sm" disabled={status === "expired"} onclick={downloadConfigFile}>
                {t(locale, "wizardDownloadConfig")}
              </button>
              {#if session.s3fUrl}
                <a
                  href={session.s3fUrl}
                  target="_blank"
                  rel="noopener noreferrer"
                  class="btn btn-ghost btn-sm"
                >
                  {t(locale, "wizardCloudConfig")} ↗
                </a>
              {/if}
            </div>
          </div>

          <div class="fallback-box" class:highlighted={showFallback}>
            <div class="fallback-head">
              <strong>{t(locale, "wizardNotInstalledTitle")}</strong>
              <p>{t(locale, "wizardNotInstalledText")}</p>
            </div>

            <div class="fallback-step">
              <span class="step-label">{t(locale, "wizardStepDownloadApp")}</span>
              <div class="os-row">
                {#each osOptions as item (item.id)}
                  <button
                    type="button"
                    class="os-pill"
                    class:active={selectedOs === item.id}
                    onclick={() => (selectedOs = item.id)}
                  >
                    {t(locale, item.key)}
                  </button>
                {/each}
                <a
                  href={getInstallerDownloadUrl(selectedOs)}
                  download={selectedOs === "windows" ? "ProTalkStationSetup-windows-amd64.exe" : ""}
                  rel="noopener noreferrer"
                  class="btn btn-sm"
                  onclick={notifyInstallerDownload}
                >
                  {t(locale, "downloadScript")}
                </a>
              </div>
            </div>

            <div class="fallback-step">
              <span class="step-label">{t(locale, "wizardStepConfig")}</span>
              <div class="os-row">
                <button type="button" class="btn btn-sm" disabled={status === "expired"} onclick={launchDeepLink}>
                  {t(locale, "wizardRetryDeepLink")}
                </button>
                <button type="button" class="btn btn-ghost btn-sm" disabled={status === "expired"} onclick={downloadConfigFile}>
                  {t(locale, "wizardDownloadConfig")}
                </button>
              </div>
            </div>
          </div>

          {#if status !== "installed" && status !== "expired"}
            <div class="confirm-row">
              <input
                type="text"
                class="speaker-input"
                placeholder={t(locale, "wizardSpeakerModelPlaceholder")}
                bind:value={speakerModel}
                aria-label={t(locale, "wizardSpeakerModelPlaceholder")}
              />
              <button type="button" class="btn btn-sm" disabled={confirming} onclick={confirmManualInstall}>
                {t(locale, "wizardMarkInstalled")}
              </button>
            </div>
          {/if}
        {/if}
      </div>
    </div>
  </div>
{/if}

<style>
  .overlay {
    position: fixed;
    inset: 0;
    z-index: 110;
    background: rgba(5, 6, 10, 0.78);
    backdrop-filter: blur(8px);
    display: flex;
    align-items: center;
    justify-content: center;
    padding: 16px;
  }

  .wizard-modal {
    width: 560px;
    max-width: 100%;
    max-height: 92vh;
    overflow-y: auto;
    background: var(--card);
    border: 1px solid var(--line-strong);
    border-radius: 20px;
    box-shadow: var(--shadow-lg);
  }

  .wizard-head {
    display: flex;
    align-items: flex-start;
    justify-content: space-between;
    gap: 12px;
    padding: 20px 22px 16px;
    border-bottom: 1px solid var(--line);
    background: var(--bg);
  }

  .wizard-head h2 {
    margin: 0;
    font-size: 19px;
    font-weight: 700;
  }

  .wizard-bot-sub {
    margin: 4px 0 0;
    font-size: 13.5px;
    color: var(--fg2);
  }

  .close-btn {
    width: 34px;
    height: 34px;
    border-radius: 999px;
    border: 1px solid var(--line);
    background: var(--card);
    color: var(--fg2);
    cursor: pointer;
    display: grid;
    place-items: center;
    flex: none;
  }

  .close-btn:hover {
    background: var(--raise);
    color: var(--fg);
  }

  .wizard-body {
    padding: 20px 22px 24px;
    display: flex;
    flex-direction: column;
    gap: 16px;
  }

  .config-row {
    display: grid;
    grid-template-columns: 1fr 1fr;
    gap: 12px;
  }

  .field {
    display: flex;
    flex-direction: column;
    gap: 6px;
    font-size: 12.5px;
    color: var(--fg2);
  }

  .field input {
    height: 40px;
    padding: 0 12px;
    border-radius: 10px;
    border: 1px solid var(--line);
    background: var(--bg);
    color: var(--fg);
    font-size: 14px;
  }

  .field input[readonly] {
    color: var(--fg2);
  }

  .loading-row {
    display: flex;
    align-items: center;
    gap: 12px;
    padding: 18px;
    border-radius: 12px;
    background: var(--bg);
    border: 1px solid var(--line);
    color: var(--fg2);
  }

  .spinner {
    width: 22px;
    height: 22px;
    border-radius: 50%;
    border: 2.5px solid var(--line-strong);
    border-top-color: var(--primary);
    animation: spin 0.8s linear infinite;
  }

  .err-box {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 12px;
    padding: 12px 14px;
    border-radius: 12px;
    background: var(--bad-soft);
    border: 1px solid rgba(255, 123, 114, 0.3);
    color: var(--bad);
    font-size: 13.5px;
  }

  .status-strip {
    display: flex;
    align-items: center;
    gap: 10px;
    padding: 11px 14px;
    border-radius: 12px;
    background: var(--bg);
    border: 1px solid var(--line);
    font-size: 13.5px;
  }

  .status-dot {
    width: 10px;
    height: 10px;
    border-radius: 50%;
    background: var(--warn);
    flex: none;
  }

  .status-strip[data-status="claimed"] .status-dot {
    background: var(--primary);
  }

  .status-strip[data-status="installed"] .status-dot {
    background: var(--ok);
  }

  .status-strip[data-status="expired"] .status-dot {
    background: var(--bad);
  }

  .status-text {
    flex: 1;
    color: var(--fg);
  }

  .primary-action {
    display: flex;
    flex-direction: column;
    gap: 10px;
  }

  .full-btn {
    width: 100%;
    min-height: 48px;
  }

  .secondary-actions {
    display: flex;
    flex-wrap: wrap;
    gap: 8px;
  }

  .fallback-box {
    padding: 16px;
    border-radius: 14px;
    background: var(--bg);
    border: 1px solid var(--line);
    display: flex;
    flex-direction: column;
    gap: 14px;
    transition: border-color 0.2s ease, box-shadow 0.2s ease;
  }

  .fallback-box.highlighted {
    border-color: var(--primary);
    box-shadow: 0 0 0 3px rgba(102, 126, 234, 0.16);
  }

  .fallback-head strong {
    display: block;
    font-size: 14.5px;
    margin-bottom: 4px;
  }

  .fallback-head p {
    margin: 0;
    font-size: 13px;
    color: var(--fg2);
  }

  .fallback-step {
    display: flex;
    flex-direction: column;
    gap: 8px;
  }

  .step-label {
    font-size: 12.5px;
    font-weight: 600;
    color: var(--fg2);
  }

  .os-row {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 8px;
  }

  .os-pill {
    padding: 7px 11px;
    border-radius: 8px;
    border: 1px solid var(--line);
    background: var(--card);
    color: var(--fg2);
    font-size: 13px;
    font-weight: 600;
    cursor: pointer;
  }

  .os-pill.active {
    background: var(--raise);
    color: var(--fg);
    border-color: var(--primary);
  }

  .confirm-row {
    display: flex;
    gap: 8px;
    flex-wrap: wrap;
    padding-top: 8px;
    border-top: 1px solid var(--line);
  }

  .speaker-input {
    flex: 1;
    min-width: 180px;
    height: 36px;
    padding: 0 12px;
    border-radius: 9px;
    border: 1px solid var(--line);
    background: var(--bg);
    color: var(--fg);
    font-size: 13.5px;
  }

  @keyframes spin {
    to { transform: rotate(360deg); }
  }

  @media (max-width: 560px) {
    .config-row {
      grid-template-columns: 1fr;
    }
  }
</style>
