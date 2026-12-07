import { request } from './http'
import { compactParams } from './params'
import { asPage } from './response'
import type { PageResult } from './types'

export interface StockSummary {
  onHandQty: number
  reservedQty: number
  availableQty: number
}

export interface StockRecord {
  id?: number
  itemId: number
  itemCode?: string | null
  itemName?: string | null
  unit?: string | null
  warehouseId: number
  warehouseCode?: string | null
  warehouseName?: string | null
  onHandQty: number
  reservedQty: number
  availableQty: number
  version?: number
  updatedAt?: string
}

export interface StockQuery {
  page: number
  size: number
  itemId?: number | null
  warehouseId?: number | null
  keyword?: string
  sort?: string
}

export interface ReservationRecord {
  id: number
  requestId: string
  ownerType: string
  ownerId: number
  ownerLineId?: number | null
  itemId: number
  itemCode?: string | null
  itemName?: string | null
  unit?: string | null
  warehouseId: number
  warehouseCode?: string | null
  warehouseName?: string | null
  quantity: number
  status: string
  createdAt?: string
  updatedAt?: string
}

export interface ReservationQuery {
  page: number
  size: number
  requestId?: string
  ownerType?: string
  ownerId?: number | null
  itemId?: number | null
  warehouseId?: number | null
  status?: string
}

export interface LedgerRecord {
  id?: number
  movementNo?: string | null
  requestId: string
  movementType: string
  lineNo?: number | null
  bizType: string
  bizId: number
  bizLineId?: number | null
  itemId: number
  itemCode?: string | null
  itemName?: string | null
  unit?: string | null
  warehouseId: number
  warehouseCode?: string | null
  warehouseName?: string | null
  onHandDelta: number
  reservedDelta: number
  occurredAt?: string
  createdAt?: string
}

export interface LedgerQuery {
  page: number
  size: number
  requestId?: string
  movementType?: string
  bizType?: string
  bizId?: number | null
  itemId?: number | null
  warehouseId?: number | null
}

export function listStocks(query: StockQuery): Promise<PageResult<StockRecord>> {
  return request<PageResult<StockRecord> | StockRecord[]>({
    url: '/inventory/stocks',
    method: 'GET',
    params: compactParams({
      page: query.page,
      size: query.size,
      itemId: query.itemId,
      warehouseId: query.warehouseId,
      keyword: query.keyword,
      sort: query.sort,
    }),
  }).then((data) => asPage(data, query.page, query.size))
}

export function getStockSummary(): Promise<StockSummary> {
  return request<StockSummary>({
    url: '/inventory/stocks/summary',
    method: 'GET',
  })
}

export function listReservations(
  query: ReservationQuery,
): Promise<PageResult<ReservationRecord>> {
  return request<PageResult<ReservationRecord> | ReservationRecord[]>({
    url: '/inventory/reservations',
    method: 'GET',
    params: compactParams({
      page: query.page,
      size: query.size,
      requestId: query.requestId,
      ownerType: query.ownerType,
      ownerId: query.ownerId,
      itemId: query.itemId,
      warehouseId: query.warehouseId,
      status: query.status,
    }),
  }).then((data) => asPage(data, query.page, query.size))
}

export function listLedgers(query: LedgerQuery): Promise<PageResult<LedgerRecord>> {
  return request<PageResult<LedgerRecord> | LedgerRecord[]>({
    url: '/inventory/ledgers',
    method: 'GET',
    params: compactParams({
      page: query.page,
      size: query.size,
      requestId: query.requestId,
      movementType: query.movementType,
      bizType: query.bizType,
      bizId: query.bizId,
      itemId: query.itemId,
      warehouseId: query.warehouseId,
    }),
  }).then((data) => asPage(data, query.page, query.size))
}
