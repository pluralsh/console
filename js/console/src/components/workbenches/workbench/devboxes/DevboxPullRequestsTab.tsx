import {
  PullRequestList,
  withAge,
} from 'components/workbenches/common/PullRequestList'
import { Flex } from '@pluralsh/design-system'
import { RectangleSkeleton } from 'components/utils/SkeletonLoaders'
import { DevboxInstanceFragment } from 'generated/graphql'
import { Link } from 'react-router-dom'
import styled from 'styled-components'
import { prProvenance, prThreadLink } from './DevboxChips'
import { useDevboxPullRequests } from './devboxPullRequests'
import { CreatePrButton } from './DevboxInstanceHeader'
import { threadTitle } from './devboxThreads'
import { DevboxLoadError, DevboxUnavailable } from './DevboxUnavailable'

// the instance's pull requests, each linking back to the thread that opened it
export function DevboxPullRequestsTab({
  instance,
  live,
  highlighted,
}: {
  instance: DevboxInstanceFragment
  live: boolean
  highlighted?: Nullable<string>
}) {
  const { pullRequests, loading, error, refetch } = useDevboxPullRequests(
    instance.id
  )
  if (error)
    return (
      <DevboxLoadError
        what="pull requests"
        error={error}
        // a failed retry reports itself through error
        onRetry={() => refetch().catch(() => {})}
      />
    )
  if (loading)
    return (
      <Flex
        direction="column"
        gap="small"
      >
        <RectangleSkeleton
          $height="xlarge"
          $width="100%"
        />
        <RectangleSkeleton
          $height="xlarge"
          $width="100%"
        />
      </Flex>
    )

  return pullRequests.length ? (
    <PullRequestList
      pullRequests={pullRequests}
      highlighted={highlighted}
      titleTooltip={prProvenance}
      caption={(pr) => {
        const threadLink = prThreadLink(pr)
        return withAge(
          pr,
          pr.devboxThread && threadLink ? (
            <ThreadLinkSC to={threadLink}>
              {threadTitle(pr.devboxThread)}
            </ThreadLinkSC>
          ) : (
            'Opened outside a session'
          )
        )
      }}
    />
  ) : (
    // the button only shows once the instance has changes to open a pr from
    <DevboxUnavailable
      title="No pull requests yet"
      message="Pull requests opened from this instance's changes show up here."
    >
      {live && <CreatePrButton instance={instance} />}
    </DevboxUnavailable>
  )
}

const ThreadLinkSC = styled(Link)(({ theme }) => ({
  color: theme.colors['text-light'],
  textDecoration: 'none',
  '&:hover': { textDecoration: 'underline' },
}))
