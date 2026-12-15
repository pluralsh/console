// from https://github.com/rsuite/rsuite/blob/main/src/DateInput/hooks/useIsFocused.ts
import React, { useState } from 'react'

interface FocusEventOptions {
  onFocus?: React.FocusEventHandler<HTMLInputElement>
  onBlur?: React.FocusEventHandler<HTMLInputElement>
}

export function useIsFocused({
  onFocus: onFocusProp,
  onBlur: onBlurProp,
}: FocusEventOptions): [boolean, FocusEventOptions] {
  const [isFocused, setIsFocused] = useState(false)

  const onFocus = (event: React.FocusEvent<HTMLInputElement>) => {
    setIsFocused(true)
    onFocusProp?.(event)
  }

  const onBlur = (event: React.FocusEvent<HTMLInputElement>) => {
    setIsFocused(false)
    onBlurProp?.(event)
  }

  return [isFocused, { onFocus, onBlur }]
}

export default useIsFocused
