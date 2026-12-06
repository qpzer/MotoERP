<script setup lang="ts">
import MasterDataPage from '../components/masterdata/MasterDataPage.vue'
import type { MasterDataConfig } from '../components/masterdata/types'
import { itemApi } from '../api/masterdata'

const statusOptions = [
  { label: '启用', value: 'ACTIVE' },
  { label: '停用', value: 'DISABLED' },
]

const itemTypeOptions = [
  { label: '原材料', value: 'RAW_MATERIAL' },
  { label: '组件', value: 'COMPONENT' },
  { label: '产成品', value: 'FINISHED_GOOD' },
]

const config: MasterDataConfig = {
  title: '产品资料',
  description:
    '维护产品编码、名称、类型、单位和启停状态。BOM 和业务单据只引用已存在且启用的产品。',
  noun: '产品',
  searchPlaceholder: '搜索产品编码或名称',
  writePermission: 'inventory:item:write',
  api: itemApi,
  statusOptions,
  sortOptions: [
    { label: '创建时间（新→旧）', value: 'createdAt,desc' },
    { label: '创建时间（旧→新）', value: 'createdAt,asc' },
    { label: '编码（A→Z）', value: 'code,asc' },
    { label: '名称（A→Z）', value: 'name,asc' },
  ],
  columns: [
    { prop: 'code', label: '产品编码', minWidth: 140, kind: 'code' },
    { prop: 'name', label: '产品名称', minWidth: 180 },
    { prop: 'itemType', label: '类型', width: 110, kind: 'itemType' },
    { prop: 'unit', label: '单位', width: 90 },
    { prop: 'status', label: '状态', width: 90, kind: 'status' },
    { prop: 'version', label: '版本', width: 80 },
    { prop: 'updatedAt', label: '更新时间', width: 175, kind: 'datetime' },
  ],
  fields: [
    { prop: 'code', label: '产品编码', type: 'text', required: true, maxlength: 64 },
    { prop: 'name', label: '产品名称', type: 'text', required: true, maxlength: 160 },
    {
      prop: 'itemType',
      label: '产品类型',
      type: 'select',
      required: true,
      options: itemTypeOptions,
    },
    { prop: 'unit', label: '单位', type: 'text', required: true, maxlength: 16 },
    { prop: 'status', label: '状态', type: 'select', required: true, options: statusOptions },
  ],
  defaults: {
    code: '',
    name: '',
    itemType: 'RAW_MATERIAL',
    unit: '',
    status: 'ACTIVE',
  },
}
</script>

<template>
  <MasterDataPage :config="config" />
</template>
