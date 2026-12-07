export interface OrderLineDraft {
  uid: number
  itemId: number | null
  quantity: number
  unitPrice: number
  itemCode?: string | null
  itemName?: string | null
  unit?: string | null
}

let nextLineUid = 1

export function createOrderLineDraft(
  values: Partial<Omit<OrderLineDraft, 'uid'>> = {},
): OrderLineDraft {
  return {
    uid: nextLineUid++,
    itemId: values.itemId ?? null,
    quantity: values.quantity ?? 1,
    unitPrice: values.unitPrice ?? 0,
    itemCode: values.itemCode ?? null,
    itemName: values.itemName ?? null,
    unit: values.unit ?? null,
  }
}

export function validateOrderLines(lines: OrderLineDraft[]): string {
  if (lines.length === 0) {
    return '至少需要一行产品明细。'
  }
  const itemIds = new Set<number>()
  for (let index = 0; index < lines.length; index += 1) {
    const line = lines[index]
    if (line.itemId === null) {
      return `第 ${index + 1} 行请选择产品。`
    }
    if (itemIds.has(line.itemId)) {
      return '同一张单据中产品不能重复。'
    }
    if (!Number.isFinite(line.quantity) || line.quantity <= 0) {
      return `第 ${index + 1} 行的数量必须大于 0。`
    }
    if (!Number.isFinite(line.unitPrice) || line.unitPrice < 0) {
      return `第 ${index + 1} 行的单价不能小于 0。`
    }
    itemIds.add(line.itemId)
  }
  return ''
}

export function orderLinesPreviewTotal(lines: OrderLineDraft[]): number {
  return lines.reduce((total, line) => {
    if (!Number.isFinite(line.quantity) || !Number.isFinite(line.unitPrice)) {
      return total
    }
    return total + line.quantity * line.unitPrice
  }, 0)
}
