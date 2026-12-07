import { request } from './http'
import { compactParams } from './params'
import { asPage } from './response'
import type { PageResult } from './types'

export interface ProductionMaterialRecord {
  id: number
  lineNo: number
  componentItemId: number
  componentCode: string
  componentName: string
  unit: string
  requiredQty: number
  issuedQty: number
}

export interface ProductionOrderRecord {
  id: number
  orderNo: string
  productItemId: number
  productCode: string
  productName: string
  unit: string
  warehouseId: number
  warehouseCode?: string | null
  warehouseName?: string | null
  plannedQty: number
  bomId: number
  bomVersion: number
  status: string
  version: number
  createdAt?: string
  updatedAt?: string
  materials?: ProductionMaterialRecord[] | null
}

export interface ProductionOrderPayload {
  productItemId: number
  warehouseId: number
  plannedQty: number
  bomId: number
  version?: number
}

export interface ProductionOrderQuery {
  page: number
  size: number
  keyword?: string
  status?: string
  productItemId?: number | null
  warehouseId?: number | null
  sort?: string
}

export function listProductionOrders(
  query: ProductionOrderQuery,
): Promise<PageResult<ProductionOrderRecord>> {
  return request<PageResult<ProductionOrderRecord> | ProductionOrderRecord[]>({
    url: '/mes/production-orders',
    method: 'GET',
    params: compactParams({
      page: query.page,
      size: query.size,
      keyword: query.keyword,
      status: query.status,
      productItemId: query.productItemId,
      warehouseId: query.warehouseId,
      sort: query.sort,
    }),
  }).then((data) => asPage(data, query.page, query.size))
}

export function getProductionOrder(id: number): Promise<ProductionOrderRecord> {
  return request<ProductionOrderRecord>({
    url: `/mes/production-orders/${id}`,
    method: 'GET',
  })
}

export function createProductionOrder(
  payload: ProductionOrderPayload,
  idempotencyKey: string,
): Promise<ProductionOrderRecord> {
  return request<ProductionOrderRecord>(
    {
      url: '/mes/production-orders',
      method: 'POST',
      data: payload,
    },
    idempotencyKey,
  )
}

export function updateProductionOrder(
  id: number,
  payload: ProductionOrderPayload,
  idempotencyKey: string,
): Promise<ProductionOrderRecord> {
  return request<ProductionOrderRecord>(
    {
      url: `/mes/production-orders/${id}`,
      method: 'PUT',
      data: payload,
    },
    idempotencyKey,
  )
}

export function releaseProductionOrder(
  id: number,
  version: number,
  idempotencyKey: string,
): Promise<ProductionOrderRecord> {
  return request<ProductionOrderRecord>(
    {
      url: `/mes/production-orders/${id}/release`,
      method: 'POST',
      data: { version },
    },
    idempotencyKey,
  )
}

export function cancelProductionOrder(
  id: number,
  version: number,
  idempotencyKey: string,
): Promise<ProductionOrderRecord> {
  return request<ProductionOrderRecord>(
    {
      url: `/mes/production-orders/${id}/cancel`,
      method: 'POST',
      data: { version },
    },
    idempotencyKey,
  )
}

export function issueProductionOrder(
  id: number,
  version: number,
  idempotencyKey: string,
): Promise<ProductionOrderRecord> {
  return request<ProductionOrderRecord>(
    {
      url: `/mes/production-orders/${id}/issue`,
      method: 'POST',
      data: { version },
    },
    idempotencyKey,
  )
}

export function completeProductionOrder(
  id: number,
  version: number,
  idempotencyKey: string,
): Promise<ProductionOrderRecord> {
  return request<ProductionOrderRecord>(
    {
      url: `/mes/production-orders/${id}/complete`,
      method: 'POST',
      data: { version },
    },
    idempotencyKey,
  )
}
