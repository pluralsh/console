import usePersistedState from 'components/hooks/usePersistedState'
import { DisplayPanel } from 'components/utils/display/DisplayPanel'
import { PAGE_SIDECAR_WIDTH } from 'components/layout/PageLayout'
import { PAGE_TOOLBAR_HEIGHT } from 'components/layout/PageToolbar'
import { ReactNode } from 'react'
import styled from 'styled-components'
import { DetailsPanelToggle } from './WorkbenchDetailsView'
import { WorkbenchSearchInput } from './WorkbenchSearchInput'

// a toggle's 40px frame, the header's padding on both sides and the border
const COLLAPSED_WIDTH = 57

// A list page's search and display options, as a left sidebar like the other
// workbench pages have. It collapses to just the toggle that brings it back,
// with the details view's toggles, and remembers which it was left as.
export function useWorkbenchFiltersSidebar({
  storageKey,
  search,
  onSearchChange,
  placeholder,
  children,
}: {
  storageKey: string
  search: string
  onSearchChange: (value: string) => void
  placeholder: string
  // the page's display options
  children: ReactNode
}) {
  const [collapsed, setCollapsed] = usePersistedState(
    `${storageKey}-filters-collapsed`,
    false
  )

  return {
    width: collapsed ? COLLAPSED_WIDTH : PAGE_SIDECAR_WIDTH,
    content: (
      <SidebarSC $width={collapsed ? COLLAPSED_WIDTH : PAGE_SIDECAR_WIDTH}>
        <HeaderSC>
          {!collapsed && (
            <SearchSC>
              <WorkbenchSearchInput
                size="small"
                value={search}
                onChange={onSearchChange}
                placeholder={placeholder}
              />
            </SearchSC>
          )}
          <DetailsPanelToggle
            expand={collapsed}
            label={collapsed ? 'Show search and filters' : 'Hide'}
            onClick={() => setCollapsed(!collapsed)}
          />
        </HeaderSC>
        {!collapsed && (
          <BodySC>
            <DisplayPanel>{children}</DisplayPanel>
          </BodySC>
        )}
      </SidebarSC>
    ),
  }
}

const SidebarSC = styled.div<{ $width: number }>(({ theme, $width }) => ({
  alignSelf: 'stretch',
  backgroundColor: theme.colors['fill-accent'],
  borderRight: theme.borders.hairline,
  boxSizing: 'border-box',
  display: 'flex',
  flexDirection: 'column',
  flexShrink: 0,
  height: '100%',
  minHeight: 0,
  width: $width,
}))

// level with the details view's search row
const HeaderSC = styled.div(({ theme }) => ({
  alignItems: 'center',
  borderBottom: theme.borders.hairline,
  display: 'flex',
  flexShrink: 0,
  gap: theme.spacing.xsmall,
  height: PAGE_TOOLBAR_HEIGHT,
  justifyContent: 'center',
  padding: `0 ${theme.spacing.xsmall}`,
}))

const SearchSC = styled.div(({ theme }) => ({
  flex: 1,
  minWidth: 0,
  paddingLeft: theme.spacing.xsmall,
}))

const BodySC = styled.div({
  flex: 1,
  minHeight: 0,
  overflowY: 'auto',
})
