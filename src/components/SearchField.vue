<script setup>
// Un campo de búsqueda con botón de borrar (el «×» propio del navegador no sale en todos).
import { ref } from 'vue'
import { t } from '../i18n.js'

const model = defineModel({ type: String, default: '' })
defineProps({ placeholder: { type: String, default: '' }, disabled: { type: Boolean, default: false }, testid: { type: String, default: '' } })
const emit = defineEmits(['cleared'])
const input = ref(/** @type {HTMLInputElement | null} */ (null))

function clear () {
  model.value = ''
  emit('cleared')
  input.value?.focus()
}
</script>

<template>
  <span class="search-field">
    <input ref="input" v-model="model" type="search" :placeholder="placeholder" :aria-label="placeholder" :disabled="disabled" :data-testid="testid" />
    <button v-if="model" type="button" class="clear" :aria-label="t('search.clear')" :title="t('search.clear')" :disabled="disabled"
      :data-testid="testid + '-clear'" @click="clear">×</button>
  </span>
</template>

<style scoped>
.search-field { position: relative; display: flex; flex: 1 1 16rem; min-width: 0; }
.search-field input { flex: 1; min-width: 0; padding-right: 2.4rem; }
.search-field input::-webkit-search-cancel-button { display: none; }
.clear { position: absolute; right: .35rem; top: 50%; transform: translateY(-50%); width: 1.9rem; height: 1.9rem; border-radius: 50%; border: 0; background: var(--dt-line); color: var(--dt-text); font-size: 1.2rem; line-height: 1; cursor: pointer; }
</style>
