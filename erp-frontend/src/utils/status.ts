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

const productionOrderLabels: Record<string, string> = {
  DRAFT: '草稿',
  RELEASED: '已下达',
  IN_PROGRESS: '生产中',
  COMPLETED: '已完成',
  CANCELLED: '已取消',
}

const productionOrderTypes: Record<string, TagType> = {
  DRAFT: 'info',
  RELEASED: 'primary',
  IN_PROGRESS: 'warning',
  COMPLETED: 'success',
  CANCELLED: 'danger',
}

const purchaseOrderLabels: Record<string, string> = {
  DRAFT: '草稿',
  APPROVED: '已审批',
  RECEIVING: '收货中',
  RECEIVED: '已收货',
  CANCELLED: '已取消',
}

const purchaseOrderTypes: Record<string, TagType> = {
  DRAFT: 'info',
  APPROVED: 'primary',
  RECEIVING: 'warning',
  RECEIVED: 'success',
  CANCELLED: 'danger',
}

const instructionLabels: Record<string, string> = {
  PROCESSING: '处理中',
  SUCCEEDED: '已完成',
  FAILED: '失败',
}

const instructionTypes: Record<string, TagType> = {
  PROCESSING: 'warning',
  SUCCEEDED: 'success',
  FAILED: 'danger',
}

const financeLabels: Record<string, string> = {
  OPEN: '未核销',
  PARTIALLY_SETTLED: '部分核销',
  SETTLED: '已结清',
}

const financeTypes: Record<string, TagType> = {
  OPEN: 'warning',
  PARTIALLY_SETTLED: 'primary',
  SETTLED: 'success',
}

const settlementTypeLabels: Record<string, string> = {
  RECEIPT: '收款',
  PAYMENT: '付款',
}

const settlementMethodLabels: Record<string, string> = {
  BANK_TRANSFER: '银行转账',
  CASH: '现金',
  ALIPAY: '支付宝',
  WECHAT: '微信',
  OTHER: '其他',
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

const bizTypeLabels: Record<string, string> = {
  SALES_SHIPMENT: '销售发货',
  PURCHASE_RECEIPT: '采购收货',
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

export function productionOrderStatusLabel(value: string): string {
  return labelOf(productionOrderLabels, value)
}

export function productionOrderStatusType(value: string): TagType {
  return typeOf(productionOrderTypes, value, 'info')
}

export function purchaseOrderStatusLabel(value: string): string {
  return labelOf(purchaseOrderLabels, value)
}

export function purchaseOrderStatusType(value: string): TagType {
  return typeOf(purchaseOrderTypes, value, 'info')
}

export function instructionStatusLabel(value: string): string {
  return labelOf(instructionLabels, value)
}

export function instructionStatusType(value: string): TagType {
  return typeOf(instructionTypes, value, 'info')
}

export function financeStatusLabel(value: string): string {
  return labelOf(financeLabels, value)
}

export function financeStatusType(value: string): TagType {
  return typeOf(financeTypes, value, 'info')
}

export function settlementTypeLabel(value: string): string {
  return labelOf(settlementTypeLabels, value)
}

export function settlementMethodLabel(value: string): string {
  return labelOf(settlementMethodLabels, value)
}

export function settlementMethodOptions(): Array<{ label: string; value: string }> {
  return Object.entries(settlementMethodLabels).map(([value, label]) => ({ value, label }))
}

export function movementTypeLabel(value: string): string {
  return labelOf(movementLabels, value)
}

export function ownerTypeLabel(value: string): string {
  return labelOf(ownerTypeLabels, value)
}

export function bizTypeLabel(value: string): string {
  return labelOf(bizTypeLabels, value)
}

export function movementTypeOptions(): Array<{ label: string; value: string }> {
  return Object.entries(movementLabels).map(([value, label]) => ({ value, label }))
}
