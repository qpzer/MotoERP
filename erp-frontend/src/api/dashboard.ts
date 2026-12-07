import { request } from './http'

export interface DashboardSummary {
  salesAmount: number
  purchaseAmount: number
  receivableBalance: number
  payableBalance: number
}

export function getDashboardSummary(): Promise<DashboardSummary> {
  return request<DashboardSummary>({
    url: '/accounting/dashboard/summary',
    method: 'GET',
  })
}
