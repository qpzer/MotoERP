<script setup lang="ts">
import { computed, onBeforeUnmount, onMounted, ref, watch } from 'vue'
import { ElOption, ElSelect } from 'element-plus'
import { customerApi, itemApi, supplierApi, warehouseApi } from '../../api/masterdata'
import type { MasterRecord, PageResult } from '../../api/types'
import { notifyApiError } from '../../utils/notify'
import type { EntityKind, EntityOption } from './types'

const props = withDefaults(
  defineProps<{
    entity: EntityKind
    disabled?: boolean
    placeholder?: string
    fallback?: EntityOption | null
    clearable?: boolean
  }>(),
  {
    disabled: false,
    placeholder: '',
    fallback: null,
    clearable: true,
  },
)

const emit = defineEmits<{
  change: [value: number | null]
  select: [value: EntityOption | null]
}>()

const model = defineModel<number | null>({ default: null })
const catalog = ref<MasterRecord[]>([])
const loading = ref(false)
let searchTimer: number | undefined

const defaultPlaceholder = computed(() => {
  if (props.entity === 'customer') {
    return '搜索客户编码或名称'
  }
  if (props.entity === 'supplier') {
    return '搜索供应商编码或名称'
  }
  if (props.entity === 'warehouse') {
    return '搜索仓库编码或名称'
  }
  return '搜索产品编码或名称'
})

onMounted(() => {
  if (props.fallback) {
    cacheFallback(props.fallback)
  }
  void search('')
})

watch(
  () => props.fallback,
  (value) => {
    if (value) {
      cacheFallback(value)
    }
  },
)

onBeforeUnmount(() => {
  window.clearTimeout(searchTimer)
})

function cacheFallback(value: EntityOption): void {
  const record: MasterRecord = {
    id: value.id,
    code: value.code ?? `#${value.id}`,
    name: value.name ?? value.code ?? `#${value.id}`,
    status: 'ACTIVE',
    version: 0,
    unit: value.unit ?? null,
  }
  cacheRecords([record])
}

function cacheRecords(records: MasterRecord[]): void {
  const map = new Map(catalog.value.map((item) => [item.id, item]))
  for (const record of records) {
    map.set(record.id, record)
  }
  catalog.value = [...map.values()]
}

function scheduleSearch(query: string): void {
  window.clearTimeout(searchTimer)
  searchTimer = window.setTimeout(() => {
    void search(query)
  }, 250)
}

async function search(keyword: string): Promise<void> {
  loading.value = true
  try {
    const result = await loadPage(keyword)
    cacheRecords(result.content)
  } catch (error) {
    notifyApiError(error)
  } finally {
    loading.value = false
  }
}

function loadPage(keyword: string): Promise<PageResult<MasterRecord>> {
  const query = {
    page: 1,
    size: 50,
    keyword: keyword || undefined,
    status: 'ACTIVE',
    sort: 'code,asc',
  }
  if (props.entity === 'customer') {
    return customerApi.list(query)
  }
  if (props.entity === 'supplier') {
    return supplierApi.list(query)
  }
  if (props.entity === 'warehouse') {
    return warehouseApi.list(query)
  }
  return itemApi.list(query)
}

function optionLabel(item: MasterRecord): string {
  const code = item.code || `#${item.id}`
  const name = item.name || code
  const label = name === code ? code : `${code} · ${name}`
  const unit =
    props.entity === 'item' && typeof item.unit === 'string' && item.unit
      ? ` / ${item.unit}`
      : ''
  return `${label}${unit}`
}

function handleChange(value: number | null): void {
  const id = value ?? null
  const selected = id === null ? null : (catalog.value.find((item) => item.id === id) ?? null)
  emit('change', id)
  emit(
    'select',
    selected
      ? {
          id: selected.id,
          code: selected.code,
          name: selected.name,
          unit: typeof selected.unit === 'string' ? selected.unit : null,
        }
      : null,
  )
}
</script>

<template>
  <ElSelect
    v-model="model"
    filterable
    remote
    :clearable="clearable"
    :remote-method="scheduleSearch"
    :loading="loading"
    :disabled="disabled"
    :placeholder="placeholder || defaultPlaceholder"
    class="full-width"
    @change="handleChange"
  >
    <ElOption
      v-for="item in catalog"
      :key="item.id"
      :label="optionLabel(item)"
      :value="item.id"
    />
  </ElSelect>
</template>
