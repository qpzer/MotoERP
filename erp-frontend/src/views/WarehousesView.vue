<script setup lang="ts">
import MasterDataPage from '../components/masterdata/MasterDataPage.vue'
import type { MasterDataConfig } from '../components/masterdata/types'
import { warehouseApi } from '../api/masterdata'

const statusOptions = [
  { label: '启用', value: 'ACTIVE' },
  { label: '停用', value: 'DISABLED' },
]

const config: MasterDataConfig = {
  title: '仓库资料',
  description:
    '维护仓库编码、名称、位置和启停状态。停用仓库不会删除库存或历史流水。',
  noun: '仓库',
  searchPlaceholder: '搜索仓库编码或名称',
  writePermission: 'inventory:warehouse:write',
  api: warehouseApi,
  statusOptions,
  sortOptions: [
    { label: '创建时间（新→旧）', value: 'createdAt,desc' },
    { label: '创建时间（旧→新）', value: 'createdAt,asc' },
    { label: '编码（A→Z）', value: 'code,asc' },
    { label: '名称（A→Z）', value: 'name,asc' },
  ],
  columns: [
    { prop: 'code', label: '仓库编码', minWidth: 140, kind: 'code' },
    { prop: 'name', label: '仓库名称', minWidth: 180 },
    { prop: 'location', label: '位置', minWidth: 220 },
    { prop: 'status', label: '状态', width: 90, kind: 'status' },
    { prop: 'version', label: '版本', width: 80 },
    { prop: 'updatedAt', label: '更新时间', width: 175, kind: 'datetime' },
  ],
  fields: [
    { prop: 'code', label: '仓库编码', type: 'text', required: true, maxlength: 64 },
    { prop: 'name', label: '仓库名称', type: 'text', required: true, maxlength: 160 },
    {
      prop: 'location',
      label: '位置',
      type: 'textarea',
      maxlength: 500,
      rows: 2,
      span: 24,
    },
    { prop: 'status', label: '状态', type: 'select', required: true, options: statusOptions },
  ],
  defaults: {
    code: '',
    name: '',
    location: '',
    status: 'ACTIVE',
  },
}
</script>

<template>
  <MasterDataPage :config="config" />
</template>
