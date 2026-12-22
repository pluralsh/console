// useful hooks to use in development (generally meant to be removed before merging code)
import { useEffect, useId } from 'react'

// for debugging things like modals
// will label a component and log when it mounts and unmounts
export function useMountLogging(name?: string) {
  const reactId = useId()
  const id = `${name ? `${name}-` : 'component-'}${reactId}`

  useEffect(() => {
    console.log(id, 'mounted')

    return () => {
      console.log(id, 'unmounted')
    }
  }, [id])
}

// for making sure things like tables work correctly with lots of items
// duplicates the passed in array but still gives each object a unique id
export function useFillMockArr<T>(sample: T[], size: number): T[] {
  return Array(size)
    .fill(sample)
    .flat()
    .map((item, i) => ({ ...item, id: `${i}` }))
}
