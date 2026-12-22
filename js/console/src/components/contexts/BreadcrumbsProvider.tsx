import { BreadcrumbsProvider as BaseBreadcrumbsProvider } from '@pluralsh/design-system'
import { LoginContext } from 'components/contexts'
import { PropsWithChildren, useContext } from 'react'

export default function BreadcrumbsProvider(props: PropsWithChildren) {
  const { configuration } = useContext(LoginContext)
  const cluster = configuration?.manifest?.cluster

  const breadcrumbTransform = (breadcrumbs) => [
    ...(cluster ? [{ label: cluster }] : []),
    ...breadcrumbs,
  ]

  return (
    <BaseBreadcrumbsProvider
      breadcrumbsTransform={breadcrumbTransform}
      {...props}
    />
  )
}
