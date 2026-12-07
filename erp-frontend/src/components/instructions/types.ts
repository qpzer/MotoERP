export interface InstructionView {
  id: number
  instructionNo: string
  status: string
  requestId: string
  eventId?: string | null
  failureReason?: string | null
  version?: number
  createdAt?: string
  updatedAt?: string
}
