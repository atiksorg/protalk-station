<script>
  import { detectClientOs, getInstallerDownloadUrl } from "../lib/api.js";
  import { t } from "../lib/i18n.js";

  const PROTALK_LOGO = "https://account.pro-talk.ru/static/assets/ptalk_ng.png";

  let { locale, onOpenAuth, onNotify } = $props();
  let selectedOs = $state(detectClientOs());

  const osOptions = [
    { id: "windows", key: "osWindows", ext: ".ps1" },
    { id: "macos", key: "osMacos", ext: ".sh" },
    { id: "linux", key: "osLinux", ext: ".sh" },
  ];

  function osLabel(id) {
    const found = osOptions.find((o) => o.id === id) || osOptions[0];
    return t(locale, found.key);
  }

  function downloadInstaller(osId) {
    const url = getInstallerDownloadUrl(osId);
    const link = document.createElement("a");
    link.href = url;
    link.download = "";
    document.body.appendChild(link);
    link.click();
    link.remove();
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
        <button type="button" class="btn" onclick={() => downloadInstaller(selectedOs)}>
          {t(locale, "downloadFor")} {osLabel(selectedOs)}
        </button>
      </div>
    </div>

    <div class="hero-visual" aria-hidden="true">
      <div class="speaker-stage">
        <div class="voice-ring outer"></div>
        <div class="voice-ring mid"></div>
        <div class="speaker-body">
          <div class="speaker-top">
            <img src={PROTALK_LOGO} alt="" width="44" height="44" />
          </div>
          <div class="speaker-wave">
            <span></span><span></span><span></span><span></span><span></span>
          </div>
          <div class="speaker-protocol mono">wss://live.pro-talk.ru/ws</div>
        </div>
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

      <button type="button" class="btn btn-primary" onclick={() => downloadInstaller(selectedOs)}>
        {t(locale, "downloadScript")} ({osLabel(selectedOs)})
      </button>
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
    <a href="https://pro-talk.ru" target="_blank" rel="noopener noreferrer">pro-talk.ru ↗</a>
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
    grid-template-columns: minmax(0, 1.15fr) minmax(0, 0.85fr);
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
  }

  .speaker-stage {
    position: relative;
    width: 310px;
    height: 310px;
    display: grid;
    place-items: center;
  }

  .voice-ring {
    position: absolute;
    border-radius: 50%;
    border: 1px solid rgba(102, 126, 234, 0.32);
    animation: pulse 4s ease-in-out infinite;
  }

  .voice-ring.outer {
    inset: 4px;
    border-color: rgba(118, 75, 162, 0.22);
  }

  .voice-ring.mid {
    inset: 30px;
    animation-delay: 0.9s;
  }

  .speaker-body {
    position: relative;
    width: 214px;
    padding: 26px 20px 22px;
    border-radius: 28px;
    background: linear-gradient(180deg, #1d2030 0%, #131520 100%);
    border: 1px solid var(--line-strong);
    box-shadow: 0 24px 60px rgba(0, 0, 0, 0.55), inset 0 1px 0 rgba(255, 255, 255, 0.08);
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 18px;
  }

  .speaker-top {
    width: 78px;
    height: 78px;
    border-radius: 50%;
    background: radial-gradient(circle at 35% 30%, rgba(102, 126, 234, 0.35), rgba(118, 75, 162, 0.14));
    border: 2px solid rgba(102, 126, 234, 0.65);
    display: grid;
    place-items: center;
    box-shadow: 0 0 28px rgba(102, 126, 234, 0.38);
  }

  .speaker-top img {
    width: 42px;
    height: 42px;
    object-fit: contain;
  }

  .speaker-wave {
    display: flex;
    align-items: center;
    gap: 6px;
    height: 28px;
  }

  .speaker-wave span {
    width: 4px;
    border-radius: 4px;
    background: linear-gradient(180deg, var(--primary) 0%, var(--primary-end) 100%);
    animation: eq 1.4s ease-in-out infinite;
  }

  .speaker-wave span:nth-child(1) { height: 10px; animation-delay: 0s; }
  .speaker-wave span:nth-child(2) { height: 22px; animation-delay: 0.18s; }
  .speaker-wave span:nth-child(3) { height: 28px; animation-delay: 0.36s; }
  .speaker-wave span:nth-child(4) { height: 18px; animation-delay: 0.52s; }
  .speaker-wave span:nth-child(5) { height: 12px; animation-delay: 0.7s; }

  .speaker-protocol {
    font-size: 11px;
    color: var(--fg2);
    background: rgba(255, 255, 255, 0.04);
    border: 1px solid var(--line);
    border-radius: 8px;
    padding: 5px 9px;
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

  @keyframes pulse {
    0%, 100% { transform: scale(0.97); opacity: 0.55; }
    50% { transform: scale(1.03); opacity: 1; }
  }

  @keyframes eq {
    0%, 100% { transform: scaleY(0.55); }
    50% { transform: scaleY(1.1); }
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
