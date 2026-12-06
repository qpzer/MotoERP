<script setup lang="ts">
import { computed } from 'vue'
import { ElAlert, ElButton, ElMessage } from 'element-plus'
import type { ApiError } from '../api/errors'
import { copyText } from '../utils/clipboard'

const props = withDefaults(
  defineProps<{
    error: ApiError | null
    title?: string
    closable?: boolean
  }>(),
  {
    title: '操作未完成',
    closable: false,
  },
)

const emit = defineEmits<{
  close: []
}>()

const fieldErrors = computed(() => props.error?.fieldErrors ?? [])

async function copyTraceId(): Promise<void> {
  const traceId = props.error?.traceId
  if (!traceId) {
    return
  }
  if (await copyText(traceId)) {
    ElMessage.success('traceId 已复制')
  } else {
    ElMessage.warning('复制失败，请手动选择 traceId')
  }
}
</script>

<template>
  <ElAlert
    v-if="error"
    class="api-error-alert"
    type="error"
    :closable="closable"
    show-icon
    @close="emit('close')"
  >
    <template #title>
      <span class="api-error-title">{{ title }}</span>
      <span v-if="error.status" class="api-error-status">HTTP {{ error.status }}</span>
    </template>

    <p class="api-error-message">{{ error.message }}</p>

    <div class="api-error-meta">
      <span v-if="error.code">错误码：<code>{{ error.code }}</code></span>
      <span v-if="error.traceId" class="trace-line">
        traceId：<code>{{ error.traceId }}</code>
        <ElButton link type="primary" size="small" @click="copyTraceId">复制</ElButton>
      </span>
    </div>

    <ul v-if="fieldErrors.length" class="api-error-fields">
      <li v-for="item in fieldErrors" :key="`${item.field}-${item.message}`">
        {{ item.field }}：{{ item.message }}
      </li>
    </ul>

    <div v-if="$slots.actions" class="api-error-actions">
      <slot name="actions" />
    </div>
  </ElAlert>
</template>

<style scoped>
.api-error-title {
  font-weight: 600;
}

.api-error-status {
  margin-left: 0.5rem;
  color: #8b1d1d;
  font-size: 0.78rem;
  font-weight: 500;
}

.api-error-message {
  margin: 0.25rem 0 0.4rem;
  line-height: 1.5;
}

.api-error-meta {
  display: flex;
  flex-wrap: wrap;
  gap: 0.35rem 1rem;
  font-size: 0.8rem;
}

.api-error-meta code {
  word-break: break-all;
}

.trace-line {
  display: inline-flex;
  align-items: center;
  gap: 0.2rem;
}

.api-error-fields {
  margin: 0.45rem 0 0;
  padding-left: 1.15rem;
  font-size: 0.82rem;
}

.api-error-actions {
  margin-top: 0.65rem;
}
</style>
