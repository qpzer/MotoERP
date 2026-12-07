export type EntityKind = 'customer' | 'item' | 'warehouse'

export interface EntityOption {
  id: number
  code?: string | null
  name?: string | null
  unit?: string | null
}
