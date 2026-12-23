import styled from 'styled-components'

// A + that folds into a − as its section opens: the vertical stroke turns flat
// onto the horizontal one, with the docs nav's springy easing
export const PlusMinusSC = styled.span<{ $open: boolean }>(
  ({ theme, $open }) => {
    const stroke = {
      backgroundColor: theme.colors['icon-xlight'],
      borderRadius: 1,
      content: '""',
      height: 1,
      left: 0,
      position: 'absolute',
      top: 'calc(50% - 0.5px)',
      transition: 'transform 0.175s cubic-bezier(.31,1.49,.64,1)',
      width: '100%',
    } as const

    return {
      flexShrink: 0,
      height: 10,
      position: 'relative',
      width: 10,
      '&::before': stroke,
      '&::after': { ...stroke, transform: `rotate(${$open ? 0 : 90}deg)` },
      '@media (prefers-reduced-motion: reduce)': {
        '&::after': { transition: 'none' },
      },
    }
  }
)
