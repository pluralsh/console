import { TerminalPromptIcon } from '@pluralsh/design-system'
import { ComposerShelf } from 'components/workbenches/common/ComposerShelf'
import { TRUNCATE } from 'components/utils/truncate'
import { CaptionP } from 'components/utils/typography/Text'
import styled from 'styled-components'
import { DevboxThreadCommand } from './devboxIdle'

// commands the agent left running, which can outlive its turn
export function DevboxBackgroundCommands({
  commands,
  onSelect,
}: {
  commands: DevboxThreadCommand[]
  // shows a command's output in the thread
  onSelect?: (command: DevboxThreadCommand) => void
}) {
  if (!commands.length) return null
  return (
    <ComposerShelf
      defaultOpen={false}
      title={`${commands.length} background ${commands.length === 1 ? 'command' : 'commands'}`}
    >
      <ListSC>
        {commands.map((command) => (
          <ItemSC
            key={command.id}
            type="button"
            title={command.label}
            disabled={!onSelect}
            onClick={() => onSelect?.(command)}
          >
            <TerminalPromptIcon
              size={14}
              color="icon-light"
              css={{ flexShrink: 0 }}
            />
            <LabelSC>{command.label}</LabelSC>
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

const ItemSC = styled.button(({ theme }) => ({
  ...theme.partials.reset.button,
  display: 'flex',
  alignItems: 'center',
  gap: theme.spacing.small,
  minWidth: 0,
  padding: `${theme.spacing.xxsmall} ${theme.spacing.xsmall}`,
  borderRadius: theme.borderRadiuses.medium,
  textAlign: 'left',
  '&:not(:disabled)': { cursor: 'pointer' },
  '&:not(:disabled):hover': {
    backgroundColor: theme.colors['fill-zero-hover'],
  },
  '&:focus-visible': { ...theme.partials.focus.default },
}))

const LabelSC = styled(CaptionP)(({ theme }) => ({
  ...TRUNCATE,
  color: theme.colors.text,
  fontFamily: theme.fontFamilies.mono,
}))
