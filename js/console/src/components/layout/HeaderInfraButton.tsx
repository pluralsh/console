import { Button, InfrastructureIcon } from '@pluralsh/design-system'
import { useDefaultCDPath } from 'components/cd/ContinuousDeployment'
import { Link } from 'react-router-dom'

// in workbench mode, back to infra mode, on CD
export function HeaderInfraButton() {
  const cdPath = useDefaultCDPath()

  return (
    <Button
      secondary
      small
      as={Link}
      to={cdPath}
      startIcon={<InfrastructureIcon size={12} />}
    >
      Infra
    </Button>
  )
}
