import { useOutletContext } from 'react-router-dom'

import { isEmpty } from 'lodash'
import { DiffViewer } from '@pluralsh/design-system'

import { ComponentDetailsContext } from './ComponentDetails'

export default function ComponentDryRun() {
  const { component } = useOutletContext<ComponentDetailsContext>()

  const [live, desired] = [
    component?.content?.live ?? '',
    component?.content?.desired ?? '',
  ]

  return isEmpty(live) && isEmpty(desired) ? (
    <div>There is no data available yet.</div>
  ) : (
    <DiffViewer
      oldValue={live}
      newValue={desired}
    />
  )
}
