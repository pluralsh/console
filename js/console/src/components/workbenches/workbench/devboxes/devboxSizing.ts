// the box's per-instance resources, e.g. "2 CPU · 4Gi memory · 20Gi disk"
export function devboxSizing(resources: unknown): Nullable<string> {
  const parts = devboxResources(resources).map(({ label }) => label)
  return parts.length ? parts.join(' · ') : null
}

export type DevboxResource = {
  kind: 'cpu' | 'memory' | 'disk'
  value: string
  label: string
}

// each set resource, for showing with its own icon
export function devboxResources(resources: unknown): DevboxResource[] {
  if (!resources || typeof resources !== 'object') return []
  const { cpu, memory, disk } = resources as Record<string, unknown>
  return [
    cpu != null && { kind: 'cpu', value: `${cpu}`, label: `${cpu} CPU` },
    memory != null && {
      kind: 'memory',
      value: `${memory}`,
      label: `${memory} memory`,
    },
    disk != null && { kind: 'disk', value: `${disk}`, label: `${disk} disk` },
  ].filter((r): r is DevboxResource => !!r)
}
