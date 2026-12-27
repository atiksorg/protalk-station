<script>
  import { onMount } from "svelte";
  import { loginWithProTalkPayload } from "../lib/api.js";
  import { t } from "../lib/i18n.js";

  const AUTH_URL = "https://account.pro-talk.ru/login?iframe=1&embed=1";
  const ALLOWED_ORIGINS = ["https://account.pro-talk.ru", "https://eu1.account.dialog.ai.atiks.org"];

  let { locale, open, onClose, onSuccess } = $props();
  let verifying = $state(false);
  let error = $state("");

  onMount(() => {
    function handleMessage(event) {
      if (!open) return;
      if (!ALLOWED_ORIGINS.some((origin) => event.origin.startsWith(origin))) return;

      let payload = event.data;
      if (typeof payload === "string") {
        try {
          payload = JSON.parse(payload);
        } catch {
          return;
        }
      }

      if (!payload || payload.type !== "protalk_auth_success") return;

      verifying = true;
      error = "";

      loginWithProTalkPayload(payload, locale)
        .then((sessionData) => {
          onSuccess(sessionData);
          onClose();
        })
        .catch((err) => {
          error = err?.message || "Auth error";
        })
        .finally(() => {
          verifying = false;
        });
    }

    function handleKeydown(event) {
      if (open && event.key === "Escape" && !verifying) {
        onClose();
      }
    }

    window.addEventListener("message", handleMessage);
    window.addEventListener("keydown", handleKeydown);
    return () => {
      window.removeEventListener("message", handleMessage);
      window.removeEventListener("keydown", handleKeydown);
    };
  });
</script>

{#if open}
  <div
    class="overlay"
    role="dialog"
    aria-modal="true"
    aria-label={t(locale, "authModalTitle")}
    tabindex="-1"
    onclick={(event) => {
      if (event.target === event.currentTarget && !verifying) onClose();
    }}
    onkeydown={(event) => {
      if (event.key === "Escape" && !verifying) onClose();
    }}
  >
    <div class="modal">
      <div class="modal-head">
        <span class="modal-title">{t(locale, "authModalTitle")}</span>
        <button
          type="button"
          class="close-btn"
          aria-label={t(locale, "authClose")}
          disabled={verifying}
          onclick={onClose}
        >
          ✕
        </button>
      </div>

      {#if error}
        <div class="auth-error" role="alert">{error}</div>
      {/if}

      <div class="frame-wrap">
        <iframe
          src={AUTH_URL}
          title={t(locale, "authModalTitle")}
          allow="clipboard-write"
          class="auth-frame"
        ></iframe>

        {#if verifying}
          <div class="verifying">
            <div class="spinner" aria-hidden="true"></div>
            <span>{t(locale, "authLoading")}</span>
          </div>
        {/if}
      </div>
    </div>
  </div>
{/if}

<style>
  .overlay {
    position: fixed;
    inset: 0;
    z-index: 100;
    background: rgba(5, 6, 10, 0.78);
    backdrop-filter: blur(8px);
    display: flex;
    align-items: center;
    justify-content: center;
    padding: 16px;
    animation: fadeIn 0.2s ease;
  }

  .modal {
    width: 430px;
    max-width: 100%;
    height: 650px;
    max-height: 92vh;
    background: var(--card);
    border: 1px solid var(--line-strong);
    border-radius: 18px;
    overflow: hidden;
    display: flex;
    flex-direction: column;
    box-shadow: var(--shadow-lg);
    animation: slideUp 0.22s ease;
  }

  .modal-head {
    display: flex;
    align-items: center;
    justify-content: space-between;
    padding: 12px 16px;
    border-bottom: 1px solid var(--line);
    background: var(--bg);
  }

  .modal-title {
    font-size: 14.5px;
    font-weight: 700;
    color: var(--fg);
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
    transition: background-color 0.15s ease, color 0.15s ease;
  }

  .close-btn:hover:not(:disabled) {
    background: var(--raise);
    color: var(--fg);
  }

  .auth-error {
    padding: 10px 16px;
    background: var(--bad-soft);
    color: var(--bad);
    font-size: 13px;
    border-bottom: 1px solid rgba(255, 123, 114, 0.25);
  }

  .frame-wrap {
    position: relative;
    flex: 1;
    background: #fff;
  }

  .auth-frame {
    width: 100%;
    height: 100%;
    border: 0;
    display: block;
  }

  .verifying {
    position: absolute;
    inset: 0;
    background: rgba(11, 12, 16, 0.88);
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    gap: 14px;
    color: var(--fg);
    font-weight: 600;
  }

  .spinner {
    width: 32px;
    height: 32px;
    border-radius: 50%;
    border: 3px solid var(--line-strong);
    border-top-color: var(--primary);
    animation: spin 0.8s linear infinite;
  }

  @keyframes fadeIn {
    from { opacity: 0; }
    to { opacity: 1; }
  }

  @keyframes slideUp {
    from { opacity: 0; transform: translateY(16px); }
    to { opacity: 1; transform: translateY(0); }
  }

  @keyframes spin {
    to { transform: rotate(360deg); }
  }
</style>
