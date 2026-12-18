import {
  CheckIcon,
  CopyIcon,
  Tooltip,
  useCopyText,
} from '@pluralsh/design-system'
import { TRUNCATE_LEFT } from 'components/utils/truncate'
import styled from 'styled-components'

// the sandbox path doubles as the header: folders lead to the bolded file name,
// and the whole breadcrumb copies the path agents use to reference the file
export function PathBreadcrumb({ path }: { path: string }) {
  const { copied, handleCopy } = useCopyText(path, 2000)
  const segments = path.split('/').filter(Boolean)
  const fileName = segments.pop()

  return (
    <Tooltip
      label={copied ? 'Copied' : 'Copy path'}
      placement="bottom-start"
    >
      <BreadcrumbSC
        type="button"
        onClick={handleCopy}
        aria-label={`Copy path ${path}`}
      >
        <span className="segments">
          {segments.map((segment, i) => (
            <span key={i}>
              <span className="folder">{segment}</span>
              <span className="separator">/</span>
            </span>
          ))}
          <span className="file">{fileName}</span>
        </span>
        <span className="icon">
          {copied ? (
            <CheckIcon
              size={12}
              color="icon-success"
            />
          ) : (
            <CopyIcon size={12} />
          )}
        </span>
      </BreadcrumbSC>
    </Tooltip>
  )
}

const BreadcrumbSC = styled.button(({ theme }) => ({
  ...theme.partials.reset.button,
  ...theme.partials.text.body2,
  display: 'flex',
  alignItems: 'center',
  gap: theme.spacing.xsmall,
  flex: '0 1 auto',
  minWidth: 0,
  cursor: 'pointer',
  borderRadius: theme.borderRadiuses.medium,
  // long paths drop leading folders first so the file name stays visible
  '.segments': { ...TRUNCATE_LEFT, minWidth: 0 },
  '.folder': { color: theme.colors['text-xlight'] },
  '.separator': {
    color: theme.colors['text-xlight'],
    margin: `0 ${theme.spacing.xxsmall}`,
  },
  '.file': { ...theme.partials.text.body2Bold, color: theme.colors.text },
  '.icon': {
    display: 'flex',
    flexShrink: 0,
    color: theme.colors['icon-xlight'],
  },
  '&:hover': {
    '.folder': { color: theme.colors['text-light'] },
    '.icon': { color: theme.colors['icon-default'] },
  },
  '&:focus-visible': { outline: theme.borders['outline-focused'] },
}))
