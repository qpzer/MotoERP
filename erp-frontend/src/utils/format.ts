export function formatDateTime(value: unknown): string {
  if (value === null || value === undefined || value === '') {
    return '-'
  }
  const text = String(value)
  const hasZone = /(?:z|[+-]\d{2}:?\d{2})$/i.test(text)
  const date = new Date(hasZone ? text : `${text}Z`)
  if (Number.isNaN(date.getTime())) {
    return text
  }
  return date.toLocaleString('zh-CN', { hour12: false })
}

export function textValue(value: unknown): string {
  if (value === null || value === undefined || value === '') {
    return '-'
  }
  return String(value)
}

export function formatMoney(value: unknown): string {
  const number = Number(value)
  if (!Number.isFinite(number)) {
    return '-'
  }
  return `¥${number.toLocaleString('zh-CN', {
    minimumFractionDigits: 2,
    maximumFractionDigits: 2,
  })}`
}

export function formatQuantity(value: unknown): string {
  const number = Number(value)
  if (!Number.isFinite(number)) {
    return '-'
  }
  return number.toLocaleString('zh-CN', {
    minimumFractionDigits: 3,
    maximumFractionDigits: 3,
  })
}

export function formatDelta(value: unknown): string {
  const number = Number(value)
  if (!Number.isFinite(number)) {
    return '-'
  }
  const formatted = formatQuantity(number)
  return number > 0 ? `+${formatted}` : formatted
}
