<script setup>
// Crear o editar una canción. Lo que llega de fuera (pegado, compartido, de un sitio) también
// pasa por aquí para revisarlo antes de guardarlo.
import { computed } from 'vue'
import { state, saveDraft, openSong } from '../state.js'
import { sourceForUrl } from '../lib/sources.js'
import { t } from '../i18n.js'

const d = computed(() => state.draft)
const sourceName = computed(() => {
  const url = d.value?.source
  if (!url || d.value?.id) return ''
  return sourceForUrl(url)?.name || (() => { try { return new URL(url).hostname } catch { return '' } })()
})

function cancel () {
  const id = d.value?.id
  state.draft = null
  if (id) openSong(id)
  else state.view = 'library'
}
</script>

<template>
  <form v-if="d" class="editor" data-testid="editor" @submit.prevent="saveDraft">
    <p v-if="sourceName" class="note small">{{ t('editor.fromSource', { source: sourceName }) }}</p>
    <div class="row2">
      <label>{{ t('editor.title') }}<input v-model="d.title" data-testid="editor-title" required /></label>
      <label>{{ t('editor.artist') }}<input v-model="d.artist" data-testid="editor-artist" /></label>
      <label class="key">{{ t('editor.key') }}<input v-model="d.key" data-testid="editor-key" maxlength="8" /></label>
    </div>
    <label class="body">{{ t('editor.body') }}
      <textarea v-model="d.body" :placeholder="t('editor.placeholder')" spellcheck="false" data-testid="editor-body" rows="20"></textarea>
    </label>
    <div class="row end">
      <button type="button" class="btn" @click="cancel">{{ t('editor.cancel') }}</button>
      <button type="submit" class="btn primary" data-testid="editor-save">{{ t('editor.save') }}</button>
    </div>
  </form>
</template>

<style scoped>
.editor { display: flex; flex-direction: column; gap: .8rem; }
.row2 { display: grid; grid-template-columns: 2fr 2fr 1fr; gap: .6rem; }
@media (max-width: 640px) { .row2 { grid-template-columns: 1fr; } }
label { display: flex; flex-direction: column; gap: .25rem; font-size: .9rem; color: var(--dt-text-dim); }
textarea { font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; font-size: .9rem; line-height: 1.35; white-space: pre; overflow-x: auto; min-height: 50vh; }
.note { background: var(--dt-accent-soft); color: var(--dt-text); border-radius: 12px; padding: .5rem .8rem; margin: 0; }
</style>
