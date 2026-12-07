import { request } from './http'
import { compactParams } from './params'
import { asPage } from './response'
import type { PageResult } from './types'

export interface SettlementRecord {
  id: number
  settlementNo: string
  requestId: string
  settlementType: string
  targetId: number
  amount: number
  method: string
  paidAt?: string | null
  createdBy: number
  remark?: string | null
  createdAt?: string
  updatedAt?: string
}

interface FinanceAmountFields {
  id: number
  originalAmount: number
  settledAmount: number
  balance: number
  status: string
  version: number
  createdAt?: string
  updatedAt?: string
  settlements?: SettlementRecord[] | null
}

export interface ReceivableRecord extends FinanceAmountFields {
  receivableNo: string
  sourceEventId: string
  sourceShipmentId: number
  salesOrderId: number
  salesOrderNo: string
  customerId: number
  customerCode: string
  customerName: string
}

export interface PayableRecord extends FinanceAmountFields {
  payableNo: string
  sourceEventId: string
  sourceReceiptId: number
  purchaseOrderId: number
  purchaseOrderNo: string
  supplierId: number
  supplierCode: string
  supplierName: string
}

export type FinanceRecord = ReceivableRecord | PayableRecord

export interface FinanceQuery {
  page: number
  size: number
  keyword?: string
  status?: string
  sort?: string
}

export interface SettlementPayload {
  amount: number
  method: string
  paidAt?: string | null
  remark?: string | null
}

export interface SettlementQuery {
  page: number
  size: number
  targetId?: number
  settlementType?: string
  sort?: string
}

export function financeRecordNo(record: FinanceRecord): string {
  return 'receivableNo' in record ? record.receivableNo : record.payableNo
}

export function financeSourceNo(record: FinanceRecord): string {
  return 'salesOrderNo' in record ? record.salesOrderNo : record.purchaseOrderNo
}

export function financeParty(record: FinanceRecord): string {
  if ('customerName' in record) {
    return `${record.customerCode} · ${record.customerName}`
  }
  return `${record.supplierCode} · ${record.supplierName}`
}

export function financeBalance(record: FinanceRecord): number {
  const balance = Number(record.balance)
  if (Number.isFinite(balance)) {
    return balance
  }
  return Number(record.originalAmount) - Number(record.settledAmount)
}

export function listReceivables(query: FinanceQuery): Promise<PageResult<ReceivableRecord>> {
  return request<PageResult<ReceivableRecord> | ReceivableRecord[]>({
    url: '/accounting/receivables',
    method: 'GET',
    params: compactParams({
      page: query.page,
      size: query.size,
      keyword: query.keyword,
      status: query.status,
      sort: query.sort,
    }),
  }).then((data) => asPage(data, query.page, query.size))
}

export function getReceivable(id: number): Promise<ReceivableRecord> {
  return request<ReceivableRecord>({
    url: `/accounting/receivables/${id}`,
    method: 'GET',
  })
}

export function settleReceivable(
  id: number,
  payload: SettlementPayload,
  idempotencyKey: string,
): Promise<SettlementRecord> {
  return request<SettlementRecord>(
    {
      url: `/accounting/receivables/${id}/settlements`,
      method: 'POST',
      data: payload,
    },
    idempotencyKey,
  )
}

export function listPayables(query: FinanceQuery): Promise<PageResult<PayableRecord>> {
  return request<PageResult<PayableRecord> | PayableRecord[]>({
    url: '/accounting/payables',
    method: 'GET',
    params: compactParams({
      page: query.page,
      size: query.size,
      keyword: query.keyword,
      status: query.status,
      sort: query.sort,
    }),
  }).then((data) => asPage(data, query.page, query.size))
}

export function getPayable(id: number): Promise<PayableRecord> {
  return request<PayableRecord>({
    url: `/accounting/payables/${id}`,
    method: 'GET',
  })
}

export function settlePayable(
  id: number,
  payload: SettlementPayload,
  idempotencyKey: string,
): Promise<SettlementRecord> {
  return request<SettlementRecord>(
    {
      url: `/accounting/payables/${id}/settlements`,
      method: 'POST',
      data: payload,
    },
    idempotencyKey,
  )
}

export function listSettlements(
  query: SettlementQuery,
): Promise<PageResult<SettlementRecord>> {
  return request<PageResult<SettlementRecord> | SettlementRecord[]>({
    url: '/accounting/settlements',
    method: 'GET',
    params: compactParams({
      page: query.page,
      size: query.size,
      targetId: query.targetId,
      settlementType: query.settlementType,
      sort: query.sort,
    }),
  }).then((data) => asPage(data, query.page, query.size))
}
