// Hook for implementing WAI-ARIA Disclosure pattern
// https://www.w3.org/WAI/ARIA/apg/patterns/disclosure/
import { type HTMLAttributes, useId, useState } from 'react'

import { mergeProps, useKeyboard } from 'react-aria'

export interface UseDisclosureProps {
  onOpenChange?: (isOpen: boolean) => void
  isOpen?: boolean
  defaultOpen?: boolean
  id?: string
}

export function useDisclosure({
  onOpenChange,
  isOpen,
  defaultOpen = false,
  id,
}: UseDisclosureProps = {}) {
  const generatedId = useId()
  const contentId = id || generatedId
  const [isOpenControlled, setIsOpenControlled] = useState(defaultOpen)

  const open = isOpen ?? isOpenControlled

  const toggleOpen = () => {
    setIsOpenControlled(!open)
    onOpenChange?.(!open)
  }
  const { keyboardProps } = useKeyboard({
    onKeyDown(e) {
      if (e.key === 'Enter' || e.key === ' ') {
        e.preventDefault()
        toggleOpen()
      }
    },
  })

  const triggerProps: HTMLAttributes<HTMLElement> = mergeProps(keyboardProps, {
    role: 'button',
    tabIndex: 0,
    'aria-controls': contentId,
    'aria-expanded': !!open,
    onClick: () => {
      toggleOpen()
    },
  } satisfies HTMLAttributes<HTMLElement>)

  const contentProps = {
    id: contentId,
  }

  return {
    triggerProps,
    contentProps,
    isOpen: open,
  }
}
