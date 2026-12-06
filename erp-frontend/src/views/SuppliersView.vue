<script setup lang="ts">
import MasterDataPage from '../components/masterdata/MasterDataPage.vue'
import type { MasterDataConfig } from '../components/masterdata/types'
import { supplierApi } from '../api/masterdata'

const statusOptions = [
  { label: '启用', value: 'ACTIVE' },
  { label: '停用', value: 'DISABLED' },
]

const config: MasterDataConfig = {
  title: '供应商管理',
  description:
    '维护供应商编码、名称、联系人、联系方式和启停状态。停用只影响后续业务，不删除历史引用。',
  noun: '供应商',
  searchPlaceholder: '搜索供应商编码或名称',
  writePermission: 'purchase:supplier:write',
  api: supplierApi,
  statusOptions,
  sortOptions: [
    { label: '创建时间（新→旧）', value: 'createdAt,desc' },
    { label: '创建时间（旧→新）', value: 'createdAt,asc' },
    { label: '编码（A→Z）', value: 'code,asc' },
    { label: '名称（A→Z）', value: 'name,asc' },
  ],
  columns: [
    { prop: 'code', label: '供应商编码', minWidth: 140, kind: 'code' },
    { prop: 'name', label: '供应商名称', minWidth: 180 },
    { prop: 'contactName', label: '联系人', minWidth: 120 },
    { prop: 'phone', label: '电话', minWidth: 130 },
    { prop: 'email', label: '邮箱', minWidth: 180 },
    { prop: 'status', label: '状态', width: 90, kind: 'status' },
    { prop: 'version', label: '版本', width: 80 },
    { prop: 'updatedAt', label: '更新时间', width: 175, kind: 'datetime' },
  ],
  fields: [
    { prop: 'code', label: '供应商编码', type: 'text', required: true, maxlength: 64 },
    { prop: 'name', label: '供应商名称', type: 'text', required: true, maxlength: 160 },
    { prop: 'contactName', label: '联系人', type: 'text', maxlength: 100 },
    { prop: 'phone', label: '电话', type: 'text', maxlength: 64 },
    { prop: 'email', label: '邮箱', type: 'email', maxlength: 160 },
    {
      prop: 'address',
      label: '地址',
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
    contactName: '',
    phone: '',
    email: '',
    address: '',
    status: 'ACTIVE',
  },
}
</script>

<template>
  <MasterDataPage :config="config" />
</template>
