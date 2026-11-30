import {
  autoUpdate,
  flip,
  FloatingPortal,
  offset,
  shift,
  size,
  useFloating,
} from '@floating-ui/react'
import { RectangleSkeleton } from 'components/utils/SkeletonLoaders'
import { Fragment, ReactNode, useEffect, useLayoutEffect, useRef } from 'react'
import styled, { useTheme } from 'styled-components'

const MENU_MAX_HEIGHT = 320
const MENU_MAX_WIDTH = 420
const VIEWPORT_PADDING = 8

export type DevboxSuggestion = {
  key: string
  title: string
  subtitle?: Nullable<string>
  icon?: ReactNode
  kind?: string
  group?: string
  mono?: boolean
}

export function DevboxSuggestionMenu({
  label,
  items,
  active,
  loading = false,
  empty = 'No matches',
  onPick,
  onHover,
  triggerRect,
}: {
  label: string
  items: DevboxSuggestion[]
  active: number
  loading?: boolean
  empty?: string
  onPick: (index: number) => void
  onHover: (index: number) => void
  // the box of the character that opened the menu; the menu falls back to the composer when it's null
  triggerRect?: () => Nullable<DOMRect>
}) {
  const theme = useTheme()
  const listRef = useRef<HTMLDivElement>(null)
  // portaled, since the thread's scroll container clips anything above the composer
  const {
    refs: { setReference, setPositionReference, setFloating },
    elements: { domReference },
    floatingStyles,
    update,
  } = useFloating({
    placement: 'top-start',
    strategy: 'fixed',
    whileElementsMounted: autoUpdate,
    middleware: [
      offset(theme.spacingPx.xsmall),
      flip({ padding: VIEWPORT_PADDING }),
      shift({ padding: VIEWPORT_PADDING }),
      size({
        padding: VIEWPORT_PADDING,
        apply({ availableHeight, availableWidth, elements }) {
          Object.assign(elements.floating.style, {
            maxHeight: `${Math.min(MENU_MAX_HEIGHT, availableHeight)}px`,
            width: `${Math.min(MENU_MAX_WIDTH, availableWidth)}px`,
          })
        },
      }),
    ],
  })

  useLayoutEffect(() => {
    if (!domReference) return
    setPositionReference({
      contextElement: domReference,
      getBoundingClientRect: () =>
        triggerRect?.() ?? domReference.getBoundingClientRect(),
    })
  }, [domReference, triggerRect, setPositionReference])
  // typing can move the trigger character (a wrapped line, a growing prompt), which autoUpdate doesn't see
  useLayoutEffect(() => {
    update()
  })

  useEffect(() => {
    listRef.current
      ?.querySelector('[aria-selected="true"]')
      ?.scrollIntoView?.({ block: 'nearest' })
  }, [active])

  return (
    <>
      <AnchorSC
        ref={setReference}
        aria-hidden
      />
      <FloatingPortal id={theme.portals.default.id}>
        <MenuSC
          ref={(el) => {
            listRef.current = el
            setFloating(el)
          }}
          style={floatingStyles}
          role="listbox"
          aria-label={label}
        >
          {items.length === 0 ? (
            <EmptySC>
              {loading ? (
                <RectangleSkeleton
                  $width="100%"
                  $height="xlarge"
                />
              ) : (
                empty
              )}
            </EmptySC>
          ) : (
            items.map((item, idx) => (
              <Fragment key={item.key}>
                {item.group && item.group !== items[idx - 1]?.group && (
                  <GroupSC aria-hidden>{item.group}</GroupSC>
                )}
                <RowSC
                  role="option"
                  aria-selected={idx === active}
                  $active={idx === active}
                  onMouseEnter={() => onHover(idx)}
                  // mousedown fires before the textarea loses focus
                  onMouseDown={(e) => {
                    e.preventDefault()
                    onPick(idx)
                  }}
                >
                  {item.icon && <IconSC>{item.icon}</IconSC>}
                  <TextSC>
                    {item.mono ? (
                      <TitleCodeSC>{item.title}</TitleCodeSC>
                    ) : (
                      <TitleSC>{item.title}</TitleSC>
                    )}
                    {item.subtitle && <SubtitleSC>{item.subtitle}</SubtitleSC>}
                  </TextSC>
                  {item.kind && <KindSC>{item.kind}</KindSC>}
                </RowSC>
              </Fragment>
            ))
          )}
        </MenuSC>
      </FloatingPortal>
    </>
  )
}

// spans the composer (its positioned parent), whose box the menu falls back to
const AnchorSC = styled.span({
  position: 'absolute',
  inset: 0,
  pointerEvents: 'none',
})

const MenuSC = styled.div(({ theme }) => ({
  maxHeight: MENU_MAX_HEIGHT,
  overflowY: 'auto',
  zIndex: theme.zIndexes.selectPopover,
  padding: theme.spacing.xxsmall,
  borderRadius: theme.borderRadiuses.large,
  border: theme.borders.input,
  backgroundColor: theme.colors['fill-one'],
  boxShadow: theme.boxShadows.modal,
}))

const GroupSC = styled.div(({ theme }) => ({
  ...theme.partials.text.caption,
  color: theme.colors['text-xlight'],
  padding: `${theme.spacing.xsmall} ${theme.spacing.small} ${theme.spacing.xxsmall}`,
}))

const RowSC = styled.div<{ $active: boolean }>(({ theme, $active }) => ({
  display: 'flex',
  alignItems: 'center',
  gap: theme.spacing.small,
  padding: `${theme.spacing.xsmall} ${theme.spacing.small}`,
  borderRadius: theme.borderRadiuses.medium,
  cursor: 'pointer',
  background: $active ? theme.colors['fill-two'] : 'transparent',
}))

const IconSC = styled.span(({ theme }) => ({
  display: 'flex',
  flexShrink: 0,
  color: theme.colors['icon-light'],
}))

const TextSC = styled.div({
  display: 'flex',
  flexDirection: 'column',
  flex: 1,
  minWidth: 0,
})

const ellipsis = {
  whiteSpace: 'nowrap',
  overflow: 'hidden',
  textOverflow: 'ellipsis',
} as const

const TitleSC = styled.span(({ theme }) => ({
  ...theme.partials.text.caption,
  ...ellipsis,
  fontWeight: 600,
  color: theme.colors.text,
}))

const TitleCodeSC = styled.code(({ theme }) => ({
  ...theme.partials.text.caption,
  ...theme.partials.text.mono,
  ...ellipsis,
  color: theme.colors.text,
}))

const SubtitleSC = styled.span(({ theme }) => ({
  ...theme.partials.text.caption,
  ...ellipsis,
  color: theme.colors['text-xlight'],
}))

const KindSC = styled.span(({ theme }) => ({
  ...theme.partials.text.caption,
  flexShrink: 0,
  color: theme.colors['text-xlight'],
  textTransform: 'uppercase',
  letterSpacing: 0.4,
}))

const EmptySC = styled.div(({ theme }) => ({
  ...theme.partials.text.caption,
  color: theme.colors['text-xlight'],
  padding: `${theme.spacing.small} ${theme.spacing.medium}`,
  textAlign: 'center',
}))
