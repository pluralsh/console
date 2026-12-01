// mirrors Console.Schema.Workbench.sandbox_changeset/2, keep the two in sync
export const SANDBOX_MEMORY_DEFAULT = '250Mi'
export const SANDBOX_MEMORY_MIN = '16Mi'
export const SANDBOX_MEMORY_MAX = '1Gi'

const MEMORY_REGEX = /^([1-9][0-9]*)(Ki|Mi|Gi|k|M|G)$/

const MULTIPLIERS: Record<string, number> = {
  k: 1000,
  M: 1000 ** 2,
  G: 1000 ** 3,
  Ki: 1024,
  Mi: 1024 ** 2,
  Gi: 1024 ** 3,
}

export function parseSandboxMemory(value: string): number | null {
  const match = MEMORY_REGEX.exec(value)
  if (!match) return null
  return Number(match[1]) * MULTIPLIERS[match[2]]
}

// returns an error message, or null if the value is empty (uses the default) or valid
export function sandboxMemoryError(value: Nullable<string>): string | null {
  if (!value) return null
  const bytes = parseSandboxMemory(value)
  if (bytes === null)
    return `Must be a Kubernetes memory quantity, like ${SANDBOX_MEMORY_DEFAULT} or 1Gi`
  const min = parseSandboxMemory(SANDBOX_MEMORY_MIN) ?? 0
  const max = parseSandboxMemory(SANDBOX_MEMORY_MAX) ?? Infinity
  if (bytes < min || bytes > max)
    return `Must be between ${SANDBOX_MEMORY_MIN} and ${SANDBOX_MEMORY_MAX}`
  return null
}
