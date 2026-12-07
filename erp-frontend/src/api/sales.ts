import { request, requestWithStatus, type HttpResult } from './http'
import { compactParams } from './params'
import { asList, asPage } from './response'
import type { PageResult } from './types'

export interface SalesOrderLineRecord {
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

export interface SalesOrderRecord {
  id: number
  orderNo: string
  customerId: number
  customerCode: string
  customerName: string
  opportunityId?: number | null
  warehouseId: number
  warehouseCode?: string | null
  currentShipmentId?: number | null
  status: string
  lastError?: string | null
  totalAmount: number
  currency: string
  createdBy: number
  version: number
  createdAt?: string
  updatedAt?: string
  lines: SalesOrderLineRecord[]
}

export interface OrderLinePayload {
  itemId: number
  quantity: number
  unitPrice: number
}

export interface SalesOrderPayload {
  customerId: number
  warehouseId: number
  version?: number
  lines: OrderLinePayload[]
}

export interface SalesOrderQuery {
  page: number
  size: number
  keyword?: string
  status?: string
  customerId?: number | null
  sort?: string
}

export function listSalesOrders(
  query: SalesOrderQuery,
): Promise<PageResult<SalesOrderRecord>> {
  return request<PageResult<SalesOrderRecord> | SalesOrderRecord[]>({
    url: '/sales/orders',
    method: 'GET',
    params: compactParams({
      page: query.page,
      size: query.size,
      keyword: query.keyword,
      status: query.status,
      customerId: query.customerId,
      sort: query.sort,
    }),
  }).then((data) => asPage(data, query.page, query.size))
}

export function getSalesOrder(id: number): Promise<SalesOrderRecord> {
  return request<SalesOrderRecord>({
    url: `/sales/orders/${id}`,
    method: 'GET',
  })
}

export function createSalesOrder(
  payload: SalesOrderPayload,
  idempotencyKey: string,
): Promise<SalesOrderRecord> {
  return request<SalesOrderRecord>(
    {
      url: '/sales/orders',
      method: 'POST',
      data: payload,
    },
    idempotencyKey,
  )
}

export function updateSalesOrder(
  id: number,
  payload: SalesOrderPayload,
  idempotencyKey: string,
): Promise<SalesOrderRecord> {
  return request<SalesOrderRecord>(
    {
      url: `/sales/orders/${id}`,
      method: 'PUT',
      data: payload,
    },
    idempotencyKey,
  )
}

export function confirmSalesOrder(
  id: number,
  idempotencyKey: string,
): Promise<SalesOrderRecord> {
  return request<SalesOrderRecord>(
    {
      url: `/sales/orders/${id}/confirm`,
      method: 'POST',
      data: {},
    },
    idempotencyKey,
  )
}

export function cancelSalesOrder(
  id: number,
  idempotencyKey: string,
): Promise<SalesOrderRecord> {
  return request<SalesOrderRecord>(
    {
      url: `/sales/orders/${id}/cancel`,
      method: 'POST',
      data: {},
    },
    idempotencyKey,
  )
}

export interface ShipmentRecord {
  id: number
  shipmentNo: string
  salesOrderId: number
  salesOrderNo: string
  warehouseId: number
  requestId: string
  eventId?: string | null
  status: string
  failureReason?: string | null
  version: number
  createdAt?: string
  updatedAt?: string
}

export function createShipment(
  orderId: number,
  idempotencyKey: string,
): Promise<HttpResult<ShipmentRecord>> {
  return requestWithStatus<ShipmentRecord>(
    {
      url: `/sales/orders/${orderId}/shipments`,
      method: 'POST',
      data: {},
    },
    idempotencyKey,
  )
}

export function listShipments(orderId: number): Promise<ShipmentRecord[]> {
  return request<PageResult<ShipmentRecord>>({
    url: `/sales/orders/${orderId}/shipments`,
    method: 'GET',
    params: { page: 1, size: 100, sort: 'createdAt,desc' },
  }).then((data) => asList(data))
}

export function getShipment(id: number): Promise<ShipmentRecord> {
  return request<ShipmentRecord>({
    url: `/sales/shipments/${id}`,
    method: 'GET',
  })
}

export interface DemoFaultState {
  enabled: boolean
}

export function getDemoFaultState(): Promise<unknown> {
  return request<unknown>({
    url: '/sales/demo/at-failure',
    method: 'GET',
  })
}

export function setDemoFaultState(
  enabled: boolean,
  idempotencyKey: string,
): Promise<unknown> {
  return request<unknown>(
    {
      url: '/sales/demo/at-failure',
      method: 'POST',
      data: { enabled },
    },
    idempotencyKey,
  )
}

export function parseDemoFaultEnabled(data: unknown): boolean | null {
  if (typeof data === 'boolean') {
    return data
  }
  if (!data || typeof data !== 'object') {
    return null
  }
  const record = data as Record<string, unknown>
  for (const key of ['enabled', 'atFailureEnabled', 'demoAtFailureEnabled']) {
    const value = record[key]
    if (typeof value === 'boolean') {
      return value
    }
    if (typeof value === 'string') {
      const normalized = value.trim().toLowerCase()
      if (normalized === 'true') {
        return true
      }
      if (normalized === 'false') {
        return false
      }
    }
  }
  return null
}
