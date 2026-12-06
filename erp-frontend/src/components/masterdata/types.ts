import type { CrudApi } from '../../api/masterdata'

export type FieldType = 'text' | 'email' | 'textarea' | 'select'

export interface SelectOption {
  label: string
  value: string
}

export interface FormFieldConfig {
  prop: string
  label: string
  type: FieldType
  required?: boolean
  maxlength?: number
  placeholder?: string
  options?: SelectOption[]
  span?: number
  rows?: number
}

export type ColumnKind = 'text' | 'code' | 'status' | 'datetime' | 'itemType'

export interface TableColumnConfig {
  prop: string
  label: string
  minWidth?: number
  width?: number
  kind?: ColumnKind
}

export interface SortOption {
  label: string
  value: string
}

export interface MasterDataConfig {
  title: string
  description: string
  noun: string
  searchPlaceholder: string
  writePermission: string
  columns: TableColumnConfig[]
  fields: FormFieldConfig[]
  defaults: Record<string, string>
  statusOptions: SelectOption[]
  sortOptions: SortOption[]
  api: CrudApi
}
