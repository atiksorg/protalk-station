<script>
  import {
    PROTALK_PROVIDERS,
    PROTALK_VOICES_BY_PROVIDER,
    isPresetProTalkProvider,
    protalkProviderLabel,
    protalkVoicesFor,
  } from "#helpers/protalk.js";

  const CUSTOM = "__custom__";

  let {
    idPrefix = "pt",
    provider = "",
    voice = "",
    inheritedProvider = "",
    inheritedVoice = "",
    disabled = false,
    onprovider,
    onvoice,
  } = $props();

  let customProviderOpen = $state(false);
  let customVoiceOpen = $state(false);
  let prevProvider = "";
  let prevVoice = "";
  let expectedEmptyProvider = false;
  let expectedEmptyVoice = false;

  let cleanProvider = $derived((provider || "").trim());
  let cleanVoice = $derived((voice || "").trim());
  let providerSelectValue = $derived(
    customProviderOpen
      ? CUSTOM
      : !cleanProvider
        ? ""
        : isPresetProTalkProvider(cleanProvider)
          ? cleanProvider.toLowerCase()
          : CUSTOM
  );
  let showCustomProviderInput = $derived(providerSelectValue === CUSTOM);

  let effectiveProvider = $derived((cleanProvider || inheritedProvider || "").trim().toLowerCase());
  let voicePresets = $derived(protalkVoicesFor(effectiveProvider));
  let matchedVoicePreset = $derived(
    voicePresets.find((item) => item.toLowerCase() === cleanVoice.toLowerCase()) || ""
  );
  let voiceSelectValue = $derived(
    customVoiceOpen
      ? CUSTOM
      : !cleanVoice
        ? ""
        : matchedVoicePreset
          ? matchedVoicePreset
          : CUSTOM
  );
  let showCustomVoiceInput = $derived(voicePresets.length > 0 && voiceSelectValue === CUSTOM);

  let defaultProviderLabel = $derived(
    inheritedProvider
      ? `Из общих подключений (${protalkProviderLabel(inheritedProvider)})`
      : "По настройкам бота"
  );
  let defaultVoiceLabel = $derived(
    inheritedVoice
      ? `Из общих подключений (${inheritedVoice})`
      : "По настройкам бота"
  );

  $effect(() => {
    if (!cleanProvider) {
      if (expectedEmptyProvider) expectedEmptyProvider = false;
      else if (prevProvider) customProviderOpen = false;
    }
    prevProvider = cleanProvider;
  });

  $effect(() => {
    if (!cleanVoice) {
      if (expectedEmptyVoice) expectedEmptyVoice = false;
      else if (prevVoice) customVoiceOpen = false;
    }
    prevVoice = cleanVoice;
  });

  function isKnownVoiceOfAnotherProvider(currentVoice, nextProvider) {
    if (!currentVoice) return false;
    const targetList = protalkVoicesFor(nextProvider);
    if (!targetList.length) return false;
    const lower = currentVoice.toLowerCase();
    if (targetList.some((v) => v.toLowerCase() === lower)) return false;
    return Object.values(PROTALK_VOICES_BY_PROVIDER).some((list) =>
      list.some((v) => v.toLowerCase() === lower)
    );
  }

  function handleProviderSelect(event) {
    const next = event.currentTarget.value;
    if (next === CUSTOM) {
      customProviderOpen = true;
      if (isPresetProTalkProvider(cleanProvider)) {
        expectedEmptyProvider = true;
        onprovider("");
      }
      return;
    }
    customProviderOpen = false;
    customVoiceOpen = false;
    onprovider(next);
    const nextEffective = (next || inheritedProvider || "").trim().toLowerCase();
    if (isKnownVoiceOfAnotherProvider(cleanVoice, nextEffective)) {
      onvoice("");
    }
  }

  function handleCustomProviderInput(event) {
    const next = event.currentTarget.value.trim();
    if (!next) expectedEmptyProvider = true;
    onprovider(next);
  }

  function handleVoiceSelect(event) {
    const next = event.currentTarget.value;
    if (next === CUSTOM) {
      customVoiceOpen = true;
      if (matchedVoicePreset) {
        expectedEmptyVoice = true;
        onvoice("");
      }
      return;
    }
    customVoiceOpen = false;
    onvoice(next);
  }

  function handleVoiceInput(event) {
    const next = event.currentTarget.value;
    if (!next.trim()) expectedEmptyVoice = true;
    onvoice(next);
  }
</script>

<div class="f">
  <label for="{idPrefix}-provider">Провайдер ProTalk</label>
  <select id="{idPrefix}-provider" value={providerSelectValue} {disabled} onchange={handleProviderSelect}>
    <option value="">{defaultProviderLabel}</option>
    {#each PROTALK_PROVIDERS as item (item.id)}
      <option value={item.id}>{item.label}</option>
    {/each}
    <option value={CUSTOM}>Свой провайдер…</option>
  </select>
  {#if showCustomProviderInput}
    <input
      id="{idPrefix}-provider-custom"
      type="text"
      maxlength="64"
      spellcheck="false"
      autocomplete="off"
      aria-label="Свой провайдер ProTalk"
      placeholder="Идентификатор провайдера (например, beatapi)"
      value={provider}
      {disabled}
      oninput={handleCustomProviderInput}
    />
  {/if}
</div>

<div class="f">
  <label for="{idPrefix}-voice">Голос ProTalk</label>
  {#if voicePresets.length > 0}
    <select id="{idPrefix}-voice" value={voiceSelectValue} {disabled} onchange={handleVoiceSelect}>
      <option value="">{defaultVoiceLabel}</option>
      {#each voicePresets as item (item)}
        <option value={item}>{item}</option>
      {/each}
      <option value={CUSTOM}>Свой голос…</option>
    </select>
    {#if showCustomVoiceInput}
      <input
        id="{idPrefix}-voice-custom"
        type="text"
        maxlength="128"
        spellcheck="false"
        autocomplete="off"
        aria-label="Свой голос ProTalk"
        placeholder="Имя или ID голоса"
        value={voice}
        {disabled}
        oninput={handleVoiceInput}
      />
    {/if}
  {:else}
    <input
      id="{idPrefix}-voice"
      type="text"
      maxlength="128"
      spellcheck="false"
      autocomplete="off"
      placeholder={defaultVoiceLabel}
      value={voice}
      {disabled}
      oninput={handleVoiceInput}
    />
  {/if}
</div>
