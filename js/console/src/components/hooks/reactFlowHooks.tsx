import { type Edge, useEdges, useNodes } from '@xyflow/react'

export const useNodeEdges = (nodeId: Nullable<string>) => {
  const edges = useEdges()
  const outgoers = edges.filter((edge) => edge.source === nodeId)
  const incomers = edges.filter((edge) => edge.target === nodeId)

  return {
    outgoers,
    incomers,
  }
}

export const useEdgeNodes = (edge: Pick<Edge, 'source' | 'target'>) => {
  const nodes = useNodes()
  const source = nodes.find((node) => node.id === edge.source)
  const target = nodes.find((node) => node.id === edge.target)

  return {
    source,
    target,
  }
}
