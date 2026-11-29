import { TerminalIcon } from '@pluralsh/design-system'
import { ComposerShelf } from 'components/workbenches/common/ComposerShelf'
import { TRUNCATE } from 'components/utils/truncate'
import { Body2P } from 'components/utils/typography/Text'
import styled from 'styled-components'
import { DevboxThreadCommand } from './devboxIdle'

// commands the agent left running, which can outlive its turn
export function DevboxBackgroundCommands({
  commands,
}: {
  commands: DevboxThreadCommand[]
}) {
  if (!commands.length) return null
  return (
    <ComposerShelf
      defaultOpen={false}
      title={`${commands.length} background ${commands.length === 1 ? 'command' : 'commands'}`}
    >
      <ListSC>
        {commands.map(({ id, label }) => (
          <ItemSC
            key={id}
            title={label}
          >
            <TerminalIcon
              size={12}
              color="icon-xlight"
              css={{ flexShrink: 0 }}
            />
            <LabelSC>{label}</LabelSC>
          </ItemSC>
        ))}
      </ListSC>
    </ComposerShelf>
  )
}

const ListSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.xxsmall,
  padding: `${theme.spacing.xsmall} ${theme.spacing.xsmall} 0`,
}))

const ItemSC = styled.div(({ theme }) => ({
  display: 'flex',
  alignItems: 'center',
  gap: theme.spacing.small,
  minWidth: 0,
  padding: `${theme.spacing.xxsmall} ${theme.spacing.xsmall}`,
}))

const LabelSC = styled(Body2P)(({ theme }) => ({
  ...TRUNCATE,
  color: theme.colors['text-light'],
  fontFamily: theme.fontFamilies.mono,
}))
