import { request, requestWithStatus, type HttpResult } from './http'
import { compactParams } from './params'
import { asList, asPage } from './response'
import type { PageResult } from './types'
import type { OrderLinePayload } from './sales'

export interface PurchaseOrderLineRecord {
  id: number
  lineNo: number
  itemId: number
  itemCode: string
  itemName: string
  unit: string
  quantity: number
  unitPrice: number
  lineAmount: number
}

export interface PurchaseOrderRecord {
  id: number
  orderNo: string
  supplierId: number
  supplierCode: string
  supplierName: string
  warehouseId: number
  warehouseCode?: string | null
  currentReceiptId?: number | null
  status: string
  lastError?: string | null
  totalAmount: number
  currency: string
  createdBy: number
  version: number
  createdAt?: string
  updatedAt?: string
  lines: PurchaseOrderLineRecord[]
}

export interface PurchaseOrderPayload {
  supplierId: number
  warehouseId: number
  version?: number
  lines: OrderLinePayload[]
}

export interface PurchaseOrderQuery {
  page: number
  size: number
  keyword?: string
  supplierId?: number | null
  status?: string
  sort?: string
}

export interface ReceiptRecord {
  id: number
  receiptNo: string
  purchaseOrderId: number
  purchaseOrderNo: string
  warehouseId: number
  requestId: string
  eventId?: string | null
  status: string
  failureReason?: string | null
  version: number
  createdAt?: string
  updatedAt?: string
}

export function listPurchaseOrders(
  query: PurchaseOrderQuery,
): Promise<PageResult<PurchaseOrderRecord>> {
  return request<PageResult<PurchaseOrderRecord> | PurchaseOrderRecord[]>({
    url: '/purchase/orders',
    method: 'GET',
    params: compactParams({
      page: query.page,
      size: query.size,
      keyword: query.keyword,
      supplierId: query.supplierId,
      status: query.status,
      sort: query.sort,
    }),
  }).then((data) => asPage(data, query.page, query.size))
}

export function getPurchaseOrder(id: number): Promise<PurchaseOrderRecord> {
  return request<PurchaseOrderRecord>({
    url: `/purchase/orders/${id}`,
    method: 'GET',
  })
}

export function createPurchaseOrder(
  payload: PurchaseOrderPayload,
  idempotencyKey: string,
): Promise<PurchaseOrderRecord> {
  return request<PurchaseOrderRecord>(
    {
      url: '/purchase/orders',
      method: 'POST',
      data: payload,
    },
    idempotencyKey,
  )
}

export function updatePurchaseOrder(
  id: number,
  payload: PurchaseOrderPayload,
  idempotencyKey: string,
): Promise<PurchaseOrderRecord> {
  return request<PurchaseOrderRecord>(
    {
      url: `/purchase/orders/${id}`,
      method: 'PUT',
      data: payload,
    },
    idempotencyKey,
  )
}

export function approvePurchaseOrder(
  id: number,
  version: number,
  idempotencyKey: string,
): Promise<PurchaseOrderRecord> {
  return request<PurchaseOrderRecord>(
    {
      url: `/purchase/orders/${id}/approve`,
      method: 'POST',
      data: { version },
    },
    idempotencyKey,
  )
}

export function cancelPurchaseOrder(
  id: number,
  version: number,
  idempotencyKey: string,
): Promise<PurchaseOrderRecord> {
  return request<PurchaseOrderRecord>(
    {
      url: `/purchase/orders/${id}/cancel`,
      method: 'POST',
      data: { version },
    },
    idempotencyKey,
  )
}

export function createReceipt(
  orderId: number,
  idempotencyKey: string,
): Promise<HttpResult<ReceiptRecord>> {
  return requestWithStatus<ReceiptRecord>(
    {
      url: `/purchase/orders/${orderId}/receipts`,
      method: 'POST',
      data: {},
    },
    idempotencyKey,
  )
}

export function listReceipts(orderId: number): Promise<ReceiptRecord[]> {
  return request<PageResult<ReceiptRecord> | ReceiptRecord[]>({
    url: `/purchase/orders/${orderId}/receipts`,
    method: 'GET',
    params: { page: 1, size: 100, sort: 'createdAt,desc' },
  }).then((data) => asList(data))
}

export function getReceipt(id: number): Promise<ReceiptRecord> {
  return request<ReceiptRecord>({
    url: `/purchase/receipts/${id}`,
    method: 'GET',
  })
}
