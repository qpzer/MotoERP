export type TagType = 'primary' | 'success' | 'info' | 'warning' | 'danger'

const salesOrderLabels: Record<string, string> = {
  DRAFT: '草稿',
  CONFIRMED: '已确认',
  SHIPPING: '发货中',
  SHIPPED: '已发货',
  CANCELLED: '已取消',
}

const salesOrderTypes: Record<string, TagType> = {
  DRAFT: 'info',
  CONFIRMED: 'primary',
  SHIPPING: 'warning',
  SHIPPED: 'success',
  CANCELLED: 'danger',
}

const opportunityLabels: Record<string, string> = {
  OPEN: '开放',
  WON: '赢单',
  LOST: '输单',
}

const opportunityTypes: Record<string, TagType> = {
  OPEN: 'warning',
  WON: 'success',
  LOST: 'danger',
}

const reservationLabels: Record<string, string> = {
  RESERVED: '已预占',
  CONSUMED: '已消耗',
  RELEASED: '已释放',
}

const reservationTypes: Record<string, TagType> = {
  RESERVED: 'warning',
  CONSUMED: 'success',
  RELEASED: 'info',
}

const movementLabels: Record<string, string> = {
  SALES_RESERVE: '销售预占',
  SALES_RELEASE: '销售释放',
  SALES_SHIP: '销售出库',
  PURCHASE_RECEIVE: '采购入库',
  PRODUCTION_RESERVE: '生产预占',
  PRODUCTION_RELEASE: '生产释放',
  PRODUCTION_ISSUE: '生产领料',
  PRODUCTION_COMPLETE: '生产完工',
  OPENING_BALANCE: '期初余额',
}

const ownerTypeLabels: Record<string, string> = {
  SALES_ORDER: '销售订单',
  MANUFACTURING_ORDER: '生产订单',
}

function labelOf(map: Record<string, string>, value: string): string {
  return map[value] ?? value
}

function typeOf(map: Record<string, TagType>, value: string, fallback: TagType): TagType {
  return map[value] ?? fallback
}

export function salesOrderStatusLabel(value: string): string {
  return labelOf(salesOrderLabels, value)
}

export function salesOrderStatusType(value: string): TagType {
  return typeOf(salesOrderTypes, value, 'info')
}

export function opportunityStatusLabel(value: string): string {
  return labelOf(opportunityLabels, value)
}

export function opportunityStatusType(value: string): TagType {
  return typeOf(opportunityTypes, value, 'info')
}

export function reservationStatusLabel(value: string): string {
  return labelOf(reservationLabels, value)
}

export function reservationStatusType(value: string): TagType {
  return typeOf(reservationTypes, value, 'info')
}

export function movementTypeLabel(value: string): string {
  return labelOf(movementLabels, value)
}

export function ownerTypeLabel(value: string): string {
  return labelOf(ownerTypeLabels, value)
}

export function movementTypeOptions(): Array<{ label: string; value: string }> {
  return Object.entries(movementLabels).map(([value, label]) => ({ value, label }))
}
