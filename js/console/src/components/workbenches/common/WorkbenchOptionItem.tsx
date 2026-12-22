import { ListBoxItem } from '@pluralsh/design-system'
import { WorkbenchTinyFragment } from 'generated/graphql'
import styled from 'styled-components'
import { WorkbenchToolIcons } from './WorkbenchMetadata'

export const WORKBENCH_OPTION_WIDTH = 360

// A workbench in a switcher: its name, over its description on one line and
// its tools' icons, as its card shows them
export function workbenchOptionItem(
  workbench: Pick<
    WorkbenchTinyFragment,
    'id' | 'name' | 'description' | 'tools'
  >
) {
  const hasTools = !!workbench.tools?.some(Boolean)
  return (
    <ListBoxItem
      key={workbench.id}
      label={workbench.name}
      textValue={workbench.name}
      description={
        (workbench.description || hasTools) && (
          <MetaSC>
            <DescriptionSC title={workbench.description ?? undefined}>
              {workbench.description}
            </DescriptionSC>
            {hasTools && (
              <WorkbenchToolIcons
                tools={workbench.tools}
                iconSize={12}
              />
            )}
          </MetaSC>
        )
      }
    />
  )
}

// the item's content sizes to max-content, so the line needs a width to
// truncate within
const MetaSC = styled.span(({ theme }) => ({
  alignItems: 'center',
  display: 'flex',
  gap: theme.spacing.small,
  width: WORKBENCH_OPTION_WIDTH - 64,
}))

const DescriptionSC = styled.span(({ theme }) => ({
  ...theme.partials.text.caption,
  color: theme.colors['text-xlight'],
  flex: 1,
  minWidth: 0,
  overflow: 'hidden',
  textOverflow: 'ellipsis',
  whiteSpace: 'nowrap',
}))
