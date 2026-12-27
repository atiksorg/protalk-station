<script>
  import { removeDeviceBinding } from "../lib/api.js";
  import { t } from "../lib/i18n.js";

  let { locale, user, bots, bindings, loading, error, onRefresh, onInstallBot, onNotify } = $props();

  let search = $state("");
  let onlyActive = $state(false);
  let unbindingId = $state("");

  let filteredBots = $derived.by(() => {
    const q = search.trim().toLowerCase();
    return bots.filter((bot) => {
      if (onlyActive && !bot.active) return false;
      if (!q) return true;
      return (
        bot.name.toLowerCase().includes(q) ||
        bot.ai_model.toLowerCase().includes(q) ||
        String(bot.bot_id).includes(q)
      );
    });
  });

  function initialFor(name) {
    return (String(name || "B").trim()[0] || "B").toUpperCase();
  }

  async function handleUnbind(bindingId) {
    if (unbindingId) return;
    unbindingId = bindingId;
    try {
      await removeDeviceBinding(bindingId);
      onNotify?.(t(locale, "toastUnbound"));
      await onRefresh();
    } catch (err) {
      onNotify?.(err?.message || "Error", true);
    } finally {
      unbindingId = "";
    }
  }
</script>

<main class="cabinet container">
  <section class="cab-header">
    <div>
      <h1>{t(locale, "cabinetTitle")}</h1>
      <div class="cab-meta">
        <span>{user.email}</span>
        {#if user.expiration}
          <span class="sep">·</span>
          <span>{t(locale, "cabinetUntil")} {user.expiration}</span>
        {/if}
      </div>
    </div>

    <div class="cab-stats">
      <div class="stat-chip">
        <span class="stat-val">{bots.length}</span>
        <span class="stat-lbl">{t(locale, "cabinetTotalBots")}</span>
      </div>
      <div class="stat-chip">
        <span class="stat-val">{bindings.length}</span>
        <span class="stat-lbl">{t(locale, "cabinetBoundSpeakers")}</span>
      </div>
      <button type="button" class="btn btn-sm" disabled={loading} onclick={onRefresh}>
        {t(locale, "cabinetRefresh")}
      </button>
    </div>
  </section>

  {#if !loading && !error && bots.length > 0}
    <section class="toolbar">
      <input
        type="search"
        class="search-input"
        placeholder={t(locale, "cabinetSearchPlaceholder")}
        bind:value={search}
        aria-label={t(locale, "cabinetSearchPlaceholder")}
      />
      <label class="toggle">
        <input type="checkbox" bind:checked={onlyActive} />
        <span>{t(locale, "cabinetOnlyActive")}</span>
      </label>
    </section>
  {/if}

  {#if loading}
    <section class="bots-grid" aria-busy="true">
      {#each [1, 2, 3] as idx (idx)}
        <div class="bot-card skeleton-card">
          <div class="sk-row">
            <div class="sk-avatar"></div>
            <div class="sk-lines">
              <div class="sk-line w-60"></div>
              <div class="sk-line w-40"></div>
            </div>
          </div>
          <div class="sk-line w-90"></div>
          <div class="sk-line w-70"></div>
          <div class="sk-btn"></div>
        </div>
      {/each}
    </section>
  {:else if error}
    <section class="state-box">
      <p class="state-title">{t(locale, "cabinetLoadError")}</p>
      <p class="state-sub">{error}</p>
      <button type="button" class="btn btn-primary" onclick={onRefresh}>
        {t(locale, "cabinetRetry")}
      </button>
    </section>
  {:else if bots.length === 0}
    <section class="state-box">
      <p class="state-title">{t(locale, "cabinetEmptyTitle")}</p>
      <p class="state-sub">{t(locale, "cabinetEmptyText")}</p>
      <a
        href="https://account.pro-talk.ru"
        target="_blank"
        rel="noopener noreferrer"
        class="btn btn-primary"
      >
        {t(locale, "cabinetCreateBot")} ↗
      </a>
    </section>
  {:else if filteredBots.length === 0}
    <section class="state-box">
      <p class="state-sub">{t(locale, "cabinetNoMatches")}</p>
    </section>
  {:else}
    <section class="bots-grid">
      {#each filteredBots as bot (bot.bot_id)}
        <article class="bot-card">
          <div class="bot-head">
            {#if bot.avatar}
              <img src={bot.avatar} alt={bot.name} class="bot-avatar" width="52" height="52" />
            {:else}
              <div class="bot-avatar fallback" aria-hidden="true">{initialFor(bot.name)}</div>
            {/if}

            <div class="bot-ident">
              <h2 class="bot-name">{bot.name}</h2>
              <div class="bot-tags">
                <span class="badge" class:badge-ok={bot.active}>
                  {bot.active ? t(locale, "statusActive") : t(locale, "statusInactive")}
                </span>
                {#if bot.tarif}
                  <span class="badge">{bot.tarif}</span>
                {/if}
              </div>
            </div>
          </div>

          <div class="bot-model mono">
            <span>#{bot.bot_id}</span>
            {#if bot.ai_model}
              <span>· {bot.ai_model}</span>
            {/if}
          </div>

          {#if bot.hello}
            <p class="bot-hello">{bot.hello}</p>
          {/if}

          {#if bot.bindings && bot.bindings.length > 0}
            <div class="bindings-list">
              {#each bot.bindings as binding (binding.id)}
                <div class="binding-item">
                  <span class="binding-dot" aria-hidden="true"></span>
                  <span class="binding-label">
                    {t(locale, "boundSpeakerLabel")}: <strong>{binding.device_model}</strong>
                  </span>
                  <button
                    type="button"
                    class="unbind-btn"
                    disabled={unbindingId === binding.id}
                    onclick={() => handleUnbind(binding.id)}
                  >
                    {t(locale, "unbindBtn")}
                  </button>
                </div>
              {/each}
            </div>
          {/if}

          <div class="bot-footer">
            <button type="button" class="btn btn-primary install-btn" onclick={() => onInstallBot(bot)}>
              {t(locale, "installBtn")}
            </button>
          </div>
        </article>
      {/each}
    </section>
  {/if}
</main>

<style>
  .cabinet {
    padding-top: 36px;
    padding-bottom: 72px;
  }

  .cab-header {
    display: flex;
    align-items: flex-end;
    justify-content: space-between;
    gap: 20px;
    flex-wrap: wrap;
    margin-bottom: 24px;
  }

  .cab-header h1 {
    margin: 0;
    font-size: 28px;
    font-weight: 800;
    letter-spacing: -0.02em;
  }

  .cab-meta {
    margin-top: 6px;
    display: flex;
    align-items: center;
    gap: 8px;
    font-size: 13.5px;
    color: var(--fg2);
  }

  .sep {
    color: var(--fg3);
  }

  .cab-stats {
    display: flex;
    align-items: center;
    gap: 10px;
    flex-wrap: wrap;
  }

  .stat-chip {
    display: flex;
    align-items: baseline;
    gap: 6px;
    padding: 7px 12px;
    border-radius: 10px;
    background: var(--card);
    border: 1px solid var(--line);
  }

  .stat-val {
    font-size: 15px;
    font-weight: 800;
    color: var(--fg);
  }

  .stat-lbl {
    font-size: 12.5px;
    color: var(--fg2);
  }

  .toolbar {
    display: flex;
    align-items: center;
    gap: 14px;
    flex-wrap: wrap;
    margin-bottom: 22px;
  }

  .search-input {
    flex: 1;
    min-width: 220px;
    max-width: 380px;
    height: 42px;
    padding: 0 14px;
    border-radius: 10px;
    border: 1px solid var(--line);
    background: var(--card);
    color: var(--fg);
    font-size: 14px;
  }

  .search-input::placeholder {
    color: var(--fg3);
  }

  .toggle {
    display: inline-flex;
    align-items: center;
    gap: 8px;
    font-size: 14px;
    color: var(--fg2);
    cursor: pointer;
    user-select: none;
  }

  .toggle input {
    accent-color: var(--primary);
    width: 16px;
    height: 16px;
  }

  .bots-grid {
    display: grid;
    grid-template-columns: repeat(auto-fill, minmax(320px, 1fr));
    gap: 16px;
  }

  .bot-card {
    background: var(--card);
    border: 1px solid var(--line);
    border-radius: var(--radius-md);
    padding: 20px;
    display: flex;
    flex-direction: column;
    gap: 14px;
    transition: border-color 0.16s ease, transform 0.16s ease;
  }

  .bot-card:hover {
    border-color: var(--line-strong);
    transform: translateY(-2px);
  }

  .bot-head {
    display: flex;
    align-items: center;
    gap: 14px;
  }

  .bot-avatar {
    width: 52px;
    height: 52px;
    border-radius: 14px;
    object-fit: cover;
    border: 1px solid var(--line-strong);
    flex: none;
    background: var(--raise);
  }

  .bot-avatar.fallback {
    display: grid;
    place-items: center;
    font-size: 20px;
    font-weight: 800;
    color: #fff;
    background: linear-gradient(135deg, var(--primary) 0%, var(--primary-end) 100%);
  }

  .bot-ident {
    min-width: 0;
    flex: 1;
  }

  .bot-name {
    margin: 0 0 6px;
    font-size: 16.5px;
    font-weight: 700;
    line-height: 1.25;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }

  .bot-tags {
    display: flex;
    flex-wrap: wrap;
    gap: 6px;
  }

  .bot-model {
    font-size: 12px;
    color: var(--fg3);
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }

  .bot-hello {
    margin: 0;
    font-size: 13.5px;
    color: var(--fg2);
    display: -webkit-box;
    -webkit-line-clamp: 2;
    -webkit-box-orient: vertical;
    overflow: hidden;
  }

  .bindings-list {
    display: flex;
    flex-direction: column;
    gap: 6px;
  }

  .binding-item {
    display: flex;
    align-items: center;
    gap: 8px;
    padding: 8px 10px;
    border-radius: 10px;
    background: var(--bg);
    border: 1px solid var(--line);
    font-size: 12.5px;
    color: var(--fg2);
  }

  .binding-dot {
    width: 8px;
    height: 8px;
    border-radius: 50%;
    background: var(--ok);
    flex: none;
  }

  .binding-label {
    flex: 1;
    min-width: 0;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }

  .binding-label strong {
    color: var(--fg);
    font-weight: 600;
  }

  .unbind-btn {
    border: 0;
    background: transparent;
    color: var(--bad);
    font-size: 12px;
    font-weight: 600;
    cursor: pointer;
    padding: 4px 6px;
    border-radius: 6px;
  }

  .unbind-btn:hover:not(:disabled) {
    background: var(--bad-soft);
  }

  .bot-footer {
    margin-top: auto;
    padding-top: 4px;
  }

  .install-btn {
    width: 100%;
  }

  .state-box {
    background: var(--card);
    border: 1px solid var(--line);
    border-radius: var(--radius-md);
    padding: 40px 24px;
    text-align: center;
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 12px;
  }

  .state-title {
    margin: 0;
    font-size: 18px;
    font-weight: 700;
  }

  .state-sub {
    margin: 0;
    color: var(--fg2);
    max-width: 46ch;
  }

  .skeleton-card {
    pointer-events: none;
  }

  .sk-row {
    display: flex;
    gap: 14px;
    align-items: center;
  }

  .sk-avatar {
    width: 52px;
    height: 52px;
    border-radius: 14px;
    background: var(--raise);
  }

  .sk-lines {
    flex: 1;
    display: flex;
    flex-direction: column;
    gap: 8px;
  }

  .sk-line {
    height: 12px;
    border-radius: 6px;
    background: var(--raise);
  }

  .sk-btn {
    height: 44px;
    border-radius: 10px;
    background: var(--raise);
    margin-top: 8px;
  }

  .w-40 { width: 40%; }
  .w-60 { width: 60%; }
  .w-70 { width: 70%; }
  .w-90 { width: 90%; }
</style>
