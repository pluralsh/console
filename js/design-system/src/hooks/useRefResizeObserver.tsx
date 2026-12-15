import { type RefCallback, type RefObject, useRef } from 'react'

export function useRefResizeObserver<T extends HTMLElement>(
  ref: RefObject<T | null>,
  callback: (entry: ResizeObserverEntry, observer: ResizeObserver) => void,
  options: ResizeObserverOptions = {}
) {
  const observerRef = useRef<ResizeObserver | null>(null)
  const handleResize: ResizeObserverCallback = (entries, observer) => {
    if (!Array.isArray(entries)) {
      return
    }

    const entry = entries[0]

    if (callback) {
      callback(entry, observer)
    }
  }

  const refCallback: RefCallback<T> = (node) => {
    observerRef.current?.disconnect?.()
    ref.current = node
    if (!node) {
      observerRef.current = null

      return
    }
    observerRef.current = new ResizeObserver(handleResize)
    observerRef.current.observe(node, options)
  }

  return refCallback
}
