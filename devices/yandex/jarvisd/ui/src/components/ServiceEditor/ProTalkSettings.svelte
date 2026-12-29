<script>
  import { untrack } from "svelte";
  import { act, api } from "#helpers/core.js";
  import { parseProTalkConfigFile } from "#helpers/protalk.js";
  import ProTalkProviderFields from "./ProTalkProviderFields.svelte";
  import VpnSwitch from "./VpnSwitch.svelte";

  let { state: snapshot, refresh, action } = $props();
  let protalk = $derived(snapshot.protalk || {});
  let botId = $state(untrack(() => snapshot.protalk?.bot_id || ""));
  let botToken = $state("");
  let wsUrl = $state(untrack(() => snapshot.protalk?.ws_url || ""));
  let botName = $state(untrack(() => snapshot.protalk?.bot_name || ""));
  let provider = $state(untrack(() => snapshot.protalk?.provider || ""));
  let voice = $state(untrack(() => snapshot.protalk?.voice || ""));
  let error = $state("");
  let busy = $state(false);
  let fileInput = $state();

  async function save(button, payload, message) {
    error = "";
    busy = true;
    try {
      await act(button, async () => {
        await api("PUT", "/api/protalk", payload);
        botToken = "";
        await refresh();
      }, message);
    } catch (err) {
      error = err.message || "Не удалось сохранить настройки ProTalk.";
    } finally {
      busy = false;
    }
  }

  async function importFile(event) {
    const file = event.currentTarget.files?.[0];
    if (!file || busy) return;
    error = "";
    try {
      const cfg = await parseProTalkConfigFile(file);
      botId = cfg.bot_id;
      wsUrl = cfg.ws_url || wsUrl;
      if (cfg.bot_name) botName = cfg.bot_name;
      if (cfg.provider) provider = cfg.provider;
      if (cfg.voice) voice = cfg.voice;
      await save(
        fileInput,
        {
          ...cfg,
          provider: cfg.provider || provider.trim(),
          voice: cfg.voice || voice.trim(),
        },
        "Конфигурация ProTalk загружена"
      );
    } catch (err) {
      error = err.message || "Не удалось прочитать файл .protalk.";
    } finally {
      if (fileInput) fileInput.value = "";
    }
  }

  function submitManual(event) {
    const id = botId.trim();
    const token = botToken.trim();
    if (!id) {
      error = "Укажите ID бота.";
      return;
    }
    if (!token && !protalk.configured) {
      error = "Укажите токен бота или загрузите файл .protalk.";
      return;
    }
    return save(
      event.currentTarget,
      {
        bot_id: id,
        bot_token: token,
        ws_url: wsUrl.trim(),
        bot_name: botName.trim(),
        provider: provider.trim(),
        voice: voice.trim(),
      },
      "ProTalk сохранён"
    );
  }
</script>

<div class="f">
  <label for="pt-file">Файл конфигурации (.protalk)</label>
  <input id="pt-file" type="file" accept=".protalk,.json" bind:this={fileInput} disabled={busy} onchange={importFile} />
</div>

<div class="f">
  <label for="pt-bot-id">ID бота</label>
  <input id="pt-bot-id" type="text" maxlength="128" spellcheck="false" autocomplete="off"
    placeholder="Например, 72891" bind:value={botId} disabled={busy} />
</div>

<div class="f">
  <label for="pt-bot-token">Токен бота</label>
  <input id="pt-bot-token" type="password" maxlength="512" spellcheck="false" autocomplete="off"
    placeholder={protalk.token_mask ? `Сохранён (${protalk.token_mask})` : "Вставьте bot_token"}
    bind:value={botToken} disabled={busy} />
</div>

<div class="f">
  <label for="pt-ws-url">Адрес WebSocket</label>
  <input id="pt-ws-url" type="url" maxlength="512" spellcheck="false" autocomplete="off"
    placeholder="wss://live.pro-talk.ru/ws" bind:value={wsUrl} disabled={busy} />
</div>

<ProTalkProviderFields
  idPrefix="pt"
  {provider}
  {voice}
  disabled={busy}
  onprovider={(next) => (provider = next)}
  onvoice={(next) => (voice = next)}
/>

{#if error}<p class="err" role="alert">{error}</p>{/if}

<button type="button" class="btn primary save" disabled={busy || !botId.trim() || (!botToken.trim() && !protalk.configured)}
  onclick={submitManual}>Сохранить</button>

<VpnSwitch id="protalk" label="Через VPN" state={snapshot} {action} />

<style>
  #pt-file { width: 100%; max-width: 100%; min-width: 0; padding: 10px; height: auto; }
</style>
