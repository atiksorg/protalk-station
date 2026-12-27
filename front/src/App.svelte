<script>
  import Cabinet from "./components/Cabinet.svelte";
  import InstallWizardModal from "./components/InstallWizardModal.svelte";
  import Landing from "./components/Landing.svelte";
  import Navbar from "./components/Navbar.svelte";
  import ProTalkAuthModal from "./components/ProTalkAuthModal.svelte";
  import {
    fetchBots,
    logoutSession,
    saveUserLocale,
    setSessionToken,
  } from "./lib/api.js";

  let locale = $state("ru");
  let user = $state(null);
  let bots = $state([]);
  let bindings = $state([]);
  let loadingBots = $state(false);
  let botsError = $state("");

  let authModalOpen = $state(false);
  let installBot = $state(null);
  let toastState = $state({ text: "", isError: false, visible: false });
  let toastTimer = null;

  function showToast(text, isError = false) {
    if (toastTimer) clearTimeout(toastTimer);
    toastState = { text, isError, visible: true };
    toastTimer = setTimeout(() => {
      toastState = { ...toastState, visible: false };
    }, 3400);
  }

  async function loadUserBots() {
    if (!user) return;
    loadingBots = true;
    botsError = "";
    try {
      const data = await fetchBots();
      bots = data.bots || [];
      bindings = data.bindings || [];
    } catch (err) {
      botsError = err?.message || "Failed to fetch bots";
    } finally {
      loadingBots = false;
    }
  }

  function handleChangeLocale(nextLocale) {
    locale = nextLocale;
    document.documentElement.lang = nextLocale;
    if (user) {
      void saveUserLocale(nextLocale).catch(() => {});
    }
  }

  function handleAuthSuccess(sessionData) {
    setSessionToken(sessionData.token);
    user = sessionData.user;
    if (sessionData.user?.preferred_locale) {
      locale = sessionData.user.preferred_locale;
      document.documentElement.lang = locale;
    }
    void loadUserBots();
  }

  async function handleLogout() {
    try {
      await logoutSession();
    } catch {
      // Локально сбрасываем сессию в любом случае
    }
    setSessionToken("");
    user = null;
    bots = [];
    bindings = [];
    installBot = null;
  }
</script>

<div class="page-shell">
  <Navbar
    {locale}
    {user}
    onChangeLocale={handleChangeLocale}
    onOpenAuth={() => (authModalOpen = true)}
    onLogout={handleLogout}
  />

  {#if user}
    <Cabinet
      {locale}
      {user}
      {bots}
      {bindings}
      loading={loadingBots}
      error={botsError}
      onRefresh={loadUserBots}
      onInstallBot={(bot) => (installBot = bot)}
      onNotify={showToast}
    />
  {:else}
    <Landing
      {locale}
      onOpenAuth={() => (authModalOpen = true)}
      onNotify={showToast}
    />
  {/if}

  <ProTalkAuthModal
    {locale}
    open={authModalOpen}
    onClose={() => (authModalOpen = false)}
    onSuccess={handleAuthSuccess}
  />

  <InstallWizardModal
    {locale}
    bot={installBot}
    onClose={() => (installBot = null)}
    onInstalled={loadUserBots}
    onNotify={showToast}
  />

  {#if toastState.visible}
    <div class="toast" class:toast-error={toastState.isError} role="status" aria-live="polite">
      {toastState.text}
    </div>
  {/if}
</div>

<style>
  .page-shell {
    min-height: 100vh;
    display: flex;
    flex-direction: column;
  }

  .toast {
    position: fixed;
    right: 20px;
    bottom: 20px;
    z-index: 150;
    padding: 12px 16px;
    border-radius: 12px;
    background: var(--raise);
    border: 1px solid var(--line-strong);
    color: var(--fg);
    font-size: 13.5px;
    font-weight: 600;
    box-shadow: var(--shadow-lg);
  }

  .toast-error {
    background: var(--bad-soft);
    border-color: rgba(255, 123, 114, 0.4);
    color: var(--bad);
  }
</style>
