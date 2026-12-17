import {
  FloatingFocusManager,
  FloatingPortal,
  useDismiss,
  useInteractions,
} from '@floating-ui/react'
import {
  Button,
  Card,
  GearTrainIcon,
  useFloatingDropdown,
} from '@pluralsh/design-system'
import { useLogin } from 'components/contexts'
import { TRUNCATE } from 'components/utils/truncate'
import { DevboxFragment } from 'generated/graphql'
import { useRef, useState } from 'react'
import { Link } from 'react-router-dom'
import { getAiSettingsDevboxAbsPath } from 'routes/settingsRoutesConst'
import styled, { useTheme } from 'styled-components'
import { DevboxConditions, DevboxSummary } from './DevboxDetails'

const POPOVER_WIDTH = 400

// the box's name in the instance header, opening its details in place; its
// settings page is an admin's
export function DevboxDetailsPopover({ box }: { box: DevboxFragment }) {
  const theme = useTheme()
  const { me } = useLogin()
  const ref = useRef<HTMLButtonElement>(null)
  const [open, setOpen] = useState(false)
  const { floating, triggerRef } = useFloatingDropdown({
    triggerRef: ref,
    placement: 'left',
    width: POPOVER_WIDTH,
    minWidth: POPOVER_WIDTH,
    minHeight: 0,
    maxHeight: '80vh',
    sizeToContent: true,
    open,
    onOpenChange: setOpen,
  })
  const {
    refs: { setFloating },
    strategy,
    x,
    y,
  } = floating
  const { getReferenceProps, getFloatingProps } = useInteractions([
    useDismiss(floating.context),
  ])

  return (
    <>
      <TriggerSC
        ref={triggerRef}
        type="button"
        aria-haspopup="dialog"
        aria-expanded={open}
        {...getReferenceProps({ onClick: () => setOpen(!open) })}
      >
        {box.name}
      </TriggerSC>
      {open && (
        <FloatingPortal id={theme.portals.default.id}>
          <FloatingFocusManager
            context={floating.context}
            modal={false}
          >
            <PanelSC
              ref={setFloating}
              role="dialog"
              aria-label={`${box.name} details`}
              fillLevel={1}
              style={{ position: strategy, left: x ?? 0, top: y ?? 0 }}
              {...getFloatingProps()}
            >
              <DevboxSummary box={box} />
              <DevboxConditions box={box} />
              {me?.roles?.admin && (
                <Button
                  small
                  secondary
                  as={Link}
                  to={getAiSettingsDevboxAbsPath(box.id)}
                  startIcon={<GearTrainIcon />}
                >
                  Open in settings
                </Button>
              )}
            </PanelSC>
          </FloatingFocusManager>
        </FloatingPortal>
      )}
    </>
  )
}

// gives way before the instance's own name
const TriggerSC = styled.button(({ theme }) => ({
  ...theme.partials.reset.button,
  ...TRUNCATE,
  flexShrink: 100,
  minWidth: 0,
  font: 'inherit',
  letterSpacing: 'inherit',
  color: theme.colors['text-light'],
  cursor: 'pointer',
  '&:hover, &[aria-expanded="true"]': {
    color: theme.colors.text,
    textDecoration: 'underline',
  },
  '&:focus-visible': { outline: theme.borders['outline-focused'] },
  '@container (max-width: 320px)': { display: 'none' },
}))

const PanelSC = styled(Card)(({ theme }) => ({
  boxSizing: 'border-box',
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.medium,
  overflowY: 'auto',
  padding: theme.spacing.medium,
  boxShadow: theme.boxShadows.moderate,
  zIndex: theme.zIndexes.selectPopover,
}))
