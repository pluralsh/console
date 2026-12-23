import { InfrastructureIcon } from '@pluralsh/design-system'
import { useDefaultCDPath } from 'components/cd/ContinuousDeployment'
import { Link } from 'react-router-dom'
import styled from 'styled-components'
import { HeaderWorkbenchSelectButtonSC } from './HeaderWorkbenchSelect'

// in workbench mode, back to infra mode, on CD; styled as the Workbenches
// button it replaces
export function HeaderInfraButton() {
  const cdPath = useDefaultCDPath()

  return (
    <InfraLinkSC to={cdPath}>
      <HeaderWorkbenchSelectButtonSC
        size="small"
        showArrow={false}
        $showAnimation={false}
        leftContent={<InfrastructureIcon size={12} />}
      >
        Infra
      </HeaderWorkbenchSelectButtonSC>
    </InfraLinkSC>
  )
}

const InfraLinkSC = styled(Link)(({ theme }) => ({
  borderRadius: theme.borderRadiuses.medium,
  display: 'flex',
  flexShrink: 0,
  textDecoration: 'none',
  '&:focus-visible': { outline: theme.borders['outline-focused'] },
}))
