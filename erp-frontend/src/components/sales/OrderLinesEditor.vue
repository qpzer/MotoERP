<script setup lang="ts">
import {
  ElButton,
  ElInputNumber,
  ElTable,
  ElTableColumn,
} from 'element-plus'
import RemoteEntitySelect from '../selects/RemoteEntitySelect.vue'
import type { EntityOption } from '../selects/types'
import { formatMoney } from '../../utils/format'
import {
  createOrderLineDraft,
  type OrderLineDraft,
} from '../../utils/orderLines'

withDefaults(
  defineProps<{
    disabled?: boolean
  }>(),
  {
    disabled: false,
  },
)

const lines = defineModel<OrderLineDraft[]>('lines', { required: true })
const emit = defineEmits<{
  changed: []
}>()

function emitChanged(): void {
  emit('changed')
}

function addLine(): void {
  lines.value = [...lines.value, createOrderLineDraft()]
  emitChanged()
}

function removeLine(uid: number): void {
  if (lines.value.length <= 1) {
    return
  }
  lines.value = lines.value.filter((line) => line.uid !== uid)
  emitChanged()
}

function lineFallback(value: unknown): EntityOption | null {
  const line = value as OrderLineDraft
  if (line.itemId === null) {
    return null
  }
  if (!line.itemCode && !line.itemName) {
    return null
  }
  return {
    id: line.itemId,
    code: line.itemCode,
    name: line.itemName,
    unit: line.unit,
  }
}

function handleItemSelect(value: unknown, option: EntityOption | null): void {
  const line = value as OrderLineDraft
  line.itemCode = option?.code ?? null
  line.itemName = option?.name ?? null
  line.unit = option?.unit ?? null
  emitChanged()
}

function lineAmount(value: unknown): string {
  const line = value as OrderLineDraft
  return formatMoney(Number(line.quantity) * Number(line.unitPrice))
}
</script>

<template>
  <div class="line-editor">
    <div class="line-editor-heading">
      <div>
        <strong>产品明细</strong>
        <span class="muted-text">
          至少一行；产品不能重复，数量必须大于 0，单价不能小于 0。金额由服务端计算。
        </span>
      </div>
      <ElButton v-if="!disabled" size="small" @click="addLine">添加行</ElButton>
    </div>

    <ElTable :data="lines" size="small" row-key="uid" empty-text="暂无产品明细">
      <ElTableColumn label="行号" width="64">
        <template #default="{ $index }">{{ $index + 1 }}</template>
      </ElTableColumn>
      <ElTableColumn label="产品" min-width="280">
        <template #default="{ row }">
          <RemoteEntitySelect
            v-model="row.itemId"
            entity="item"
            :fallback="lineFallback(row)"
            :disabled="disabled"
            placeholder="搜索产品"
            @change="emitChanged"
            @select="(option) => handleItemSelect(row, option)"
          />
        </template>
      </ElTableColumn>
      <ElTableColumn label="数量" width="150">
        <template #default="{ row }">
          <ElInputNumber
            v-model="row.quantity"
            :min="0.001"
            :step="1"
            :precision="3"
            :disabled="disabled"
            controls-position="right"
            class="full-width"
            @change="emitChanged"
          />
        </template>
      </ElTableColumn>
      <ElTableColumn label="单价" width="150">
        <template #default="{ row }">
          <ElInputNumber
            v-model="row.unitPrice"
            :min="0"
            :step="0.01"
            :precision="2"
            :disabled="disabled"
            controls-position="right"
            class="full-width"
            @change="emitChanged"
          />
        </template>
      </ElTableColumn>
      <ElTableColumn label="行金额预览" width="140">
        <template #default="{ row }">{{ lineAmount(row) }}</template>
      </ElTableColumn>
      <ElTableColumn v-if="!disabled" label="操作" width="80">
        <template #default="{ row }">
          <ElButton
            link
            type="danger"
            :disabled="lines.length <= 1"
            @click="removeLine(row.uid)"
          >
            删除
          </ElButton>
        </template>
      </ElTableColumn>
    </ElTable>
  </div>
</template>
