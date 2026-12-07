<script setup lang="ts">
import { ElButton, ElTable, ElTableColumn, ElTag } from 'element-plus'
import type { InstructionView } from './types'
import { formatDateTime, textValue } from '../../utils/format'
import {
  instructionStatusLabel,
  instructionStatusType,
} from '../../utils/status'

withDefaults(
  defineProps<{
    title: string
    records: InstructionView[]
    loading?: boolean
    refreshingId?: number | null
    emptyText?: string
  }>(),
  {
    loading: false,
    refreshingId: null,
    emptyText: '暂无指令记录',
  },
)

const emit = defineEmits<{
  refresh: [id: number]
  refreshAll: []
}>()
</script>

<template>
  <div class="instruction-history">
    <div class="line-editor-heading">
      <div>
        <strong>{{ title }}</strong>
        <span class="muted-text">
          处理中只代表指令已受理；最终结果以库存完成事件回写后的状态为准。
        </span>
      </div>
      <ElButton size="small" :loading="loading" @click="emit('refreshAll')">
        刷新全部
      </ElButton>
    </div>

    <ElTable
      v-loading="loading"
      :data="records"
      size="small"
      row-key="id"
      :empty-text="emptyText"
    >
      <ElTableColumn label="指令号" min-width="150">
        <template #default="{ row }"><code>{{ row.instructionNo }}</code></template>
      </ElTableColumn>
      <ElTableColumn label="状态" width="92">
        <template #default="{ row }">
          <ElTag :type="instructionStatusType(row.status)" effect="plain">
            {{ instructionStatusLabel(row.status) }}
          </ElTag>
        </template>
      </ElTableColumn>
      <ElTableColumn label="requestId" min-width="210" show-overflow-tooltip>
        <template #default="{ row }"><code>{{ textValue(row.requestId) }}</code></template>
      </ElTableColumn>
      <ElTableColumn label="eventId" min-width="210" show-overflow-tooltip>
        <template #default="{ row }"><code>{{ textValue(row.eventId) }}</code></template>
      </ElTableColumn>
      <ElTableColumn label="失败原因" min-width="160" show-overflow-tooltip>
        <template #default="{ row }">
          <span v-if="row.failureReason" class="danger-text">{{ row.failureReason }}</span>
          <span v-else>-</span>
        </template>
      </ElTableColumn>
      <ElTableColumn label="创建时间" width="170">
        <template #default="{ row }">{{ formatDateTime(row.createdAt) }}</template>
      </ElTableColumn>
      <ElTableColumn label="更新时间" width="170">
        <template #default="{ row }">{{ formatDateTime(row.updatedAt) }}</template>
      </ElTableColumn>
      <ElTableColumn label="操作" width="80" fixed="right">
        <template #default="{ row }">
          <ElButton
            link
            type="primary"
            :loading="refreshingId === row.id"
            @click="emit('refresh', row.id)"
          >
            刷新
          </ElButton>
        </template>
      </ElTableColumn>
    </ElTable>
  </div>
</template>
