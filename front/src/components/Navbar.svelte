<script>
  import { LOCALES, t } from "../lib/i18n.js";

  const PROTALK_LOGO = "https://account.pro-talk.ru/static/assets/ptalk_ng.png";

  let { locale, user, onChangeLocale, onOpenAuth, onLogout } = $props();
</script>

<header class="topbar">
  <div class="container topbar-inner">
    <div class="brand">
      <img src={PROTALK_LOGO} alt="ProTalk" class="brand-logo" width="32" height="32" />
      <div class="brand-text">
        <span class="brand-name">ProTalk Station</span>
        <span class="brand-sub">{t(locale, "brandSub")}</span>
      </div>
    </div>

    <div class="topbar-actions">
      <div class="lang-switch" role="group" aria-label="Language">
        {#each LOCALES as item (item.code)}
          <button
            type="button"
            class="lang-btn"
            class:active={locale === item.code}
            aria-pressed={locale === item.code}
            onclick={() => onChangeLocale(item.code)}
          >
            {item.label}
          </button>
        {/each}
      </div>

      {#if user}
        <span class="user-pill" title={user.email}>{user.email}</span>
        <button type="button" class="btn btn-ghost btn-sm" onclick={onLogout}>
          {t(locale, "logoutBtn")}
        </button>
      {:else}
        <button type="button" class="btn btn-primary btn-sm" onclick={onOpenAuth}>
          {t(locale, "loginBtn")}
        </button>
      {/if}
    </div>
  </div>
</header>

<style>
  .topbar {
    position: sticky;
    top: 0;
    z-index: 40;
    background: rgba(11, 12, 16, 0.84);
    backdrop-filter: blur(14px);
    border-bottom: 1px solid var(--line);
  }

  .topbar-inner {
    height: 68px;
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 16px;
  }

  .brand {
    display: flex;
    align-items: center;
    gap: 12px;
    min-width: 0;
  }

  .brand-logo {
    width: 32px;
    height: 32px;
    border-radius: 8px;
    object-fit: contain;
    background: rgba(255, 255, 255, 0.04);
    padding: 3px;
    border: 1px solid var(--line);
    flex: none;
  }

  .brand-text {
    display: flex;
    flex-direction: column;
    line-height: 1.15;
  }

  .brand-name {
    font-size: 16px;
    font-weight: 700;
    letter-spacing: -0.01em;
    color: var(--fg);
  }

  .brand-sub {
    font-size: 11.5px;
    color: var(--fg3);
    font-weight: 500;
  }

  .topbar-actions {
    display: flex;
    align-items: center;
    gap: 12px;
  }

  .lang-switch {
    display: inline-flex;
    padding: 3px;
    border-radius: 10px;
    background: var(--card);
    border: 1px solid var(--line);
    gap: 2px;
  }

  .lang-btn {
    border: 0;
    background: transparent;
    color: var(--fg2);
    font-size: 12px;
    font-weight: 700;
    padding: 5px 9px;
    border-radius: 7px;
    cursor: pointer;
    transition: background-color 0.15s ease, color 0.15s ease;
  }

  .lang-btn:hover {
    color: var(--fg);
  }

  .lang-btn.active {
    background: var(--raise);
    color: var(--fg);
  }

  .user-pill {
    max-width: 210px;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
    padding: 6px 12px;
    border-radius: 999px;
    background: var(--card);
    border: 1px solid var(--line);
    font-size: 13px;
    color: var(--fg2);
  }

  @media (max-width: 720px) {
    .brand-sub,
    .user-pill {
      display: none;
    }
    .topbar-inner {
      height: 60px;
    }
  }
</style>
