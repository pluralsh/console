// TODO: Move into design system
import {
  EyeClosedIcon,
  EyeIcon,
  IconFrame,
  Input,
} from '@pluralsh/design-system'

import { ComponentProps, useState } from 'react'
import styled from 'styled-components'

const IconFrameStyled = styled(IconFrame)(({ theme }) => ({
  marginRight: `calc(3px - ${theme.spacing.medium})`,
  color: theme.colors['icon-light'],
}))

export function InputRevealer({
  inputProps,
  defaultRevealed = false,
  ...props
}: { defaultRevealed?: boolean } & ComponentProps<typeof Input>) {
  const [showInput, setShowInput] = useState(defaultRevealed)

  return (
    <Input
      inputProps={{
        ...inputProps,
        type: showInput ? 'text' : 'password',
      }}
      endIcon={
        <IconFrameStyled
          size="medium"
          tooltip={showInput ? 'Hide' : 'Reveal'}
          aria-label={showInput ? 'Hide' : 'Reveal'}
          clickable
          icon={showInput ? <EyeIcon /> : <EyeClosedIcon />}
          onClick={() => setShowInput((last) => !last)}
        />
      }
      {...props}
    />
  )
}
