<script>
  import {
    detectClientOs,
    getInstallerDownloadUrl,
    SERVICE_PUBLIC_URL,
    WINDOWS_INSTALLER_REPO_URL,
  } from "../lib/api.js";
  import { t } from "../lib/i18n.js";

  const HERO_SPEAKER_IMAGE =
    "https://file.pro-talk.ru/s3f/GH4JESxDZwdDYUpiBEx3UAkoGlorC0RhVRE1BFhwBVIOL11eZERhUhV5CDRVHToF.png";

  let { locale, onOpenAuth, onNotify } = $props();
  let selectedOs = $state(detectClientOs());

  const osOptions = [
    { id: "windows", key: "osWindows", ext: ".exe" },
    { id: "macos", key: "osMacos", ext: ".sh" },
    { id: "linux", key: "osLinux", ext: ".sh" },
  ];

  function osLabel(id) {
    const found = osOptions.find((o) => o.id === id) || osOptions[0];
    return t(locale, found.key);
  }

  function handleDownloadClick() {
    onNotify?.(t(locale, "toastInstallerDownloaded"));
  }
</script>

<main class="landing">
  <section class="hero container">
    <div class="hero-copy">
      <span class="badge badge-primary">{t(locale, "heroEyebrow")}</span>
      <h1>{t(locale, "heroTitle")}</h1>
      <p class="hero-lead">{t(locale, "heroLead")}</p>

      <div class="hero-cta">
        <button type="button" class="btn btn-primary" onclick={onOpenAuth}>
          {t(locale, "loginBtn")}
        </button>
        <a
          href={getInstallerDownloadUrl(selectedOs)}
          download={selectedOs === "windows" ? "ProTalkStationSetup-windows-amd64.exe" : ""}
          rel="noopener noreferrer"
          class="btn"
          onclick={handleDownloadClick}
        >
          {t(locale, "downloadFor")} {osLabel(selectedOs)}
        </a>
      </div>
    </div>

    <div class="hero-visual">
      <div class="hero-media">
        <img
          src={HERO_SPEAKER_IMAGE}
          alt={t(locale, "yandexName")}
          class="hero-speaker-img"
          decoding="async"
        />
      </div>
    </div>
  </section>

  <section class="section container">
    <h2>{t(locale, "stepsTitle")}</h2>
    <div class="steps-grid">
      <article class="step-card">
        <span class="step-num">01</span>
        <h3>{t(locale, "step1Title")}</h3>
        <p>{t(locale, "step1Text")}</p>
      </article>
      <article class="step-card">
        <span class="step-num">02</span>
        <h3>{t(locale, "step2Title")}</h3>
        <p>{t(locale, "step2Text")}</p>
      </article>
      <article class="step-card">
        <span class="step-num">03</span>
        <h3>{t(locale, "step3Title")}</h3>
        <p>{t(locale, "step3Text")}</p>
      </article>
    </div>
  </section>

  <section class="section container split-grid">
    <article class="panel">
      <h2>{t(locale, "installerTitle")}</h2>
      <p class="panel-lead">{t(locale, "installerLead")}</p>

      <div class="os-tabs" role="tablist" aria-label={t(locale, "installerTitle")}>
        {#each osOptions as item (item.id)}
          <button
            type="button"
            role="tab"
            class="os-tab"
            class:active={selectedOs === item.id}
            aria-selected={selectedOs === item.id}
            onclick={() => (selectedOs = item.id)}
          >
            {t(locale, item.key)}
            <span class="os-ext mono">{item.ext}</span>
          </button>
        {/each}
      </div>

      <div class="installer-actions">
        <a
          href={getInstallerDownloadUrl(selectedOs)}
          download={selectedOs === "windows" ? "ProTalkStationSetup-windows-amd64.exe" : ""}
          rel="noopener noreferrer"
          class="btn btn-primary"
          onclick={handleDownloadClick}
        >
          {t(locale, "downloadScript")} ({osLabel(selectedOs)})
        </a>
        {#if selectedOs === "windows"}
          <a
            href={WINDOWS_INSTALLER_REPO_URL}
            target="_blank"
            rel="noopener noreferrer"
            class="btn btn-ghost"
          >
            {t(locale, "installerRepoLink")} ↗
          </a>
        {/if}
      </div>
    </article>

    <article class="panel">
      <h2>{t(locale, "devicesTitle")}</h2>
      <div class="device-row">
        <div class="device-dot" aria-hidden="true"></div>
        <div class="device-info">
          <div class="device-title">{t(locale, "yandexName")}</div>
          <div class="device-desc">{t(locale, "yandexDesc")}</div>
        </div>
        <span class="badge badge-ok">{t(locale, "statusActive")}</span>
      </div>
      <p class="future-note">{t(locale, "futureDevicesNote")}</p>
    </article>
  </section>
</main>

<footer class="footer">
  <div class="container footer-inner">
    <span>{t(locale, "footerNote")}</span>
    <div class="footer-links">
      <a href={SERVICE_PUBLIC_URL}>station.pro-talk.ru</a>
      <a href="https://pro-talk.ru" target="_blank" rel="noopener noreferrer">pro-talk.ru ↗</a>
    </div>
  </div>
</footer>

<style>
  .landing {
    padding-bottom: 64px;
  }

  .hero {
    padding-top: 64px;
    padding-bottom: 56px;
    display: grid;
    grid-template-columns: minmax(0, 1.1fr) minmax(0, 0.9fr);
    gap: 48px;
    align-items: center;
  }

  .hero-copy h1 {
    margin: 18px 0 16px;
    font-size: clamp(32px, 4.4vw, 50px);
    line-height: 1.1;
    letter-spacing: -0.025em;
    font-weight: 800;
  }

  .hero-lead {
    margin: 0 0 28px;
    font-size: 16.5px;
    color: var(--fg2);
    max-width: 54ch;
  }

  .hero-cta {
    display: flex;
    flex-wrap: wrap;
    gap: 12px;
  }

  .hero-visual {
    display: flex;
    justify-content: center;
    align-items: center;
  }

  .hero-media {
    position: relative;
    width: min(420px, 100%);
    display: flex;
    justify-content: center;
    align-items: center;
  }

  .hero-media::before {
    content: "";
    position: absolute;
    inset: 10% 8%;
    border-radius: 50%;
    background: radial-gradient(circle, rgba(102, 126, 234, 0.28) 0%, rgba(118, 75, 162, 0.12) 48%, transparent 72%);
    filter: blur(28px);
    pointer-events: none;
  }

  .hero-speaker-img {
    position: relative;
    z-index: 1;
    width: 100%;
    height: auto;
    max-height: 420px;
    object-fit: contain;
    display: block;
    border-radius: 24px;
    filter: drop-shadow(0 24px 48px rgba(0, 0, 0, 0.55));
  }

  .installer-actions {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 10px;
  }

  .footer-links {
    display: flex;
    align-items: center;
    gap: 18px;
    flex-wrap: wrap;
  }

  .section {
    padding-top: 28px;
    padding-bottom: 28px;
  }

  .section h2 {
    margin: 0 0 20px;
    font-size: 22px;
    font-weight: 700;
    letter-spacing: -0.015em;
  }

  .steps-grid {
    display: grid;
    grid-template-columns: repeat(3, minmax(0, 1fr));
    gap: 16px;
  }

  .step-card,
  .panel {
    background: var(--card);
    border: 1px solid var(--line);
    border-radius: var(--radius-md);
    padding: 24px;
  }

  .step-num {
    display: inline-block;
    font-family: var(--mono);
    font-size: 12px;
    font-weight: 700;
    color: #b4c2ff;
    background: var(--primary-soft);
    border: 1px solid rgba(102, 126, 234, 0.35);
    padding: 3px 8px;
    border-radius: 8px;
    margin-bottom: 14px;
  }

  .step-card h3 {
    margin: 0 0 8px;
    font-size: 17px;
    font-weight: 700;
  }

  .step-card p,
  .panel-lead {
    margin: 0;
    color: var(--fg2);
    font-size: 14.5px;
  }

  .split-grid {
    display: grid;
    grid-template-columns: repeat(2, minmax(0, 1fr));
    gap: 16px;
  }

  .panel h2 {
    margin-bottom: 10px;
  }

  .os-tabs {
    display: flex;
    flex-wrap: wrap;
    gap: 8px;
    margin: 20px 0;
  }

  .os-tab {
    display: inline-flex;
    align-items: center;
    gap: 6px;
    padding: 8px 14px;
    border-radius: 10px;
    border: 1px solid var(--line);
    background: var(--bg);
    color: var(--fg2);
    font-weight: 600;
    font-size: 13.5px;
    cursor: pointer;
    transition: border-color 0.15s ease, color 0.15s ease, background-color 0.15s ease;
  }

  .os-tab:hover {
    color: var(--fg);
  }

  .os-tab.active {
    background: var(--raise);
    color: var(--fg);
    border-color: var(--primary);
  }

  .os-ext {
    font-size: 11px;
    color: var(--fg3);
  }

  .device-row {
    display: flex;
    align-items: center;
    gap: 14px;
    padding: 16px;
    border-radius: 14px;
    background: var(--bg);
    border: 1px solid var(--line);
    margin: 18px 0 16px;
  }

  .device-dot {
    width: 12px;
    height: 12px;
    border-radius: 50%;
    background: var(--ok);
    box-shadow: 0 0 12px rgba(61, 214, 140, 0.7);
    flex: none;
  }

  .device-info {
    min-width: 0;
    flex: 1;
  }

  .device-title {
    font-weight: 700;
    font-size: 15.5px;
  }

  .device-desc {
    font-size: 13px;
    color: var(--fg2);
    margin-top: 2px;
  }

  .future-note {
    margin: 0;
    font-size: 13.5px;
    color: var(--fg3);
  }

  .footer {
    border-top: 1px solid var(--line);
    padding: 24px 0;
    color: var(--fg3);
    font-size: 13.5px;
  }

  .footer-inner {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 12px;
    flex-wrap: wrap;
  }

  .footer a:hover {
    color: var(--fg);
  }

  @media (max-width: 900px) {
    .hero {
      grid-template-columns: 1fr;
      padding-top: 40px;
      gap: 32px;
    }
    .steps-grid,
    .split-grid {
      grid-template-columns: 1fr;
    }
  }
</style>
