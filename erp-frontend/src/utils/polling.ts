export interface PollingHandle {
  stop: () => void
}

export interface PollingOptions {
  intervalMs?: number
  maxAttempts?: number
  onError?: (error: unknown) => void
}

export function startPolling(
  task: () => Promise<boolean>,
  options: PollingOptions = {},
): PollingHandle {
  const intervalMs = options.intervalMs ?? 3000
  const maxAttempts = options.maxAttempts ?? 40
  let stopped = false
  let attempts = 0
  let timer: number | undefined

  function stop(): void {
    stopped = true
    if (timer !== undefined) {
      window.clearTimeout(timer)
      timer = undefined
    }
  }

  function schedule(): void {
    if (stopped) {
      return
    }
    timer = window.setTimeout(() => {
      void run()
    }, intervalMs)
  }

  async function run(): Promise<void> {
    if (stopped) {
      return
    }
    attempts += 1
    try {
      const keepGoing = await task()
      if (stopped) {
        return
      }
      if (!keepGoing || attempts >= maxAttempts) {
        stop()
        return
      }
    } catch (error) {
      options.onError?.(error)
      stop()
      return
    }
    schedule()
  }

  schedule()
  return { stop }
}
