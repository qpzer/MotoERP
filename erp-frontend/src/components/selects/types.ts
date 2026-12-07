export type EntityKind = 'customer' | 'supplier' | 'item' | 'warehouse'

export interface EntityOption {
  id: number
  code?: string | null
  name?: string | null
  unit?: string | null
}
