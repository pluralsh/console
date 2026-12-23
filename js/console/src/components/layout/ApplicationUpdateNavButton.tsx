import {
  Button,
  ICON_FRAME_ICON_SIZE,
  Tooltip,
  UpdatesIcon,
} from '@pluralsh/design-system'
import { MouseEvent, use } from 'react'
import styled from 'styled-components'

import {
  reloadApplicationUpdate,
  useApplicationUpdateAvailable,
} from './applicationUpdate'
import { SidebarContext } from './Sidebar'

// the collapsed sidebar's square, in the home item's 40px slot
const UpdateButtonSC = styled.button(({ theme }) => ({
  ...theme.partials.reset.button,
  alignItems: 'center',
  alignSelf: 'center',
  backgroundColor: theme.colors['action-primary'],
  borderRadius: theme.borderRadiuses.medium,
  cursor: 'pointer',
  display: 'flex',
  flexShrink: 0,
  height: 32,
  justifyContent: 'center',
  margin: '4px 0',
  width: 32,
  '&:hover': { backgroundColor: theme.colors['action-primary-hover'] },
  '&:focus-visible': { outline: theme.borders['outline-focused'] },
}))

export function ApplicationUpdateNavButton() {
  const { isExpanded } = use(SidebarContext)
  const updateAvailable = useApplicationUpdateAvailable()

  if (!updateAvailable) {
    return null
  }

  const update = (e: MouseEvent) => {
    e.stopPropagation()
    reloadApplicationUpdate()
  }

  // expanded, a primary button across the sidebar; collapsed, its icon in a
  // square with the message in a tooltip
  return isExpanded ? (
    <Button
      small
      startIcon={<UpdatesIcon size={ICON_FRAME_ICON_SIZE.small} />}
      onClick={update}
      css={{ alignSelf: 'stretch', flexShrink: 0, margin: '4px 0' }}
    >
      Update
    </Button>
  ) : (
    <Tooltip
      label="A new console version is available. Reload to update."
      placement="right"
    >
      <UpdateButtonSC
        type="button"
        onClick={update}
        aria-label="Update console"
      >
        <UpdatesIcon
          size={16}
          color="text-always-white"
        />
      </UpdateButtonSC>
    </Tooltip>
  )
}
