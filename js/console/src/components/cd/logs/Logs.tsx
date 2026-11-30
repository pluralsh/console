import {
  Card,
  ChartIcon,
  Input,
  SearchIcon,
  Tooltip,
} from '@pluralsh/design-system'
import { useCallback, useEffect, useMemo, useState } from 'react'

import { POLL_INTERVAL } from 'components/cluster/constants'
import {
  useLogLevelsEnabled,
  useLogsLokiLike,
} from 'components/contexts/DeploymentSettingsContext'
import { useThrottle } from 'components/hooks/useThrottle'
import { GqlError } from 'components/utils/Alert'
import { useSimpleToast } from 'components/utils/SimpleToastContext'
import { TimeRangeControl } from 'components/utils/timerange/TimeRangeControl'
import {
  rangeDurationMs,
  TIME_RANGE_PRESETS,
  type TimeRange,
} from 'components/utils/timerange/timeRange'
import { useTimeRange } from 'components/utils/timerange/useTimeRange'
import {
  LogFacetInput,
  LogLevel,
  LogQueryOperator,
  LogTimeRange,
  useLogAggregationQuery,
} from 'generated/graphql'
import styled from 'styled-components'
import { isNonNullable } from 'utils/isNonNullable'
import {
  LogsLabelsPicker,
  LogsLevelSelect,
  LogsQueryOperatorSelect,
} from './LogsFilters'
import { LogsLabels } from './LogsLabels'
import { LogsMetricsChart } from './LogsMetricsChart'
import { LogsTable } from './LogsTable'

export type LogsTimeRange = {
  start: Date
  end: Date
}

const LOG_PAGE_SIZE = 100
const DAY_SECONDS = 24 * 60 * 60

const HISTOGRAM_TOAST_KEY = 'plural:logs-histogram-disabled-toast'
const HISTOGRAM_TOAST_COOLDOWN_MS = 3 * 60 * 60 * 1000

// Returns true at most once per cooldown window, persisted across remounts/reloads.
function shouldShowHistogramToast() {
  try {
    const last = Number(localStorage.getItem(HISTOGRAM_TOAST_KEY))
    const nowMs = Date.now()
    if (last && nowMs - last < HISTOGRAM_TOAST_COOLDOWN_MS) return false
    localStorage.setItem(HISTOGRAM_TOAST_KEY, String(nowMs))
  } catch {
    // storage unavailable: fall through and show the toast
  }
  return true
}

const WEEK_MS = 7 * 24 * 60 * 60 * 1000
const LOG_RANGE_PRESETS = TIME_RANGE_PRESETS.filter(
  ({ durationMs }) => durationMs <= WEEK_MS
)
const DEFAULT_LOG_RANGE: TimeRange = { live: true, durationMs: 15 * 60 * 1000 }

export function Logs({
  serviceId,
  clusterId,
  node,
}: {
  serviceId?: string
  clusterId?: string
  /** only logs from pods scheduled on this node */
  node?: string
}) {
  const { popToast } = useSimpleToast()

  const [labels, setLabels] = useState<LogFacetInput[]>([])
  const levelsEnabled = useLogLevelsEnabled()
  const [selectedLevels, setLevels] = useState<LogLevel[]>([])
  const levels = levelsEnabled ? selectedLevels : undefined
  const [q, setQ] = useState('')
  const throttledQ = useThrottle(q, 1000)
  const [queryOperator, setQueryOperator] = useState(LogQueryOperator.Or)
  const [showMetricsChart, setShowMetricsChart] = useState(true)
  const { range, now, revision, setRange, selectWindow } =
    useTimeRange(DEFAULT_LOG_RANGE)
  // Scrolling away from the newest logs pauses polling without changing the
  // range, so the table keeps its place until the user scrolls back up.
  const [following, setFollowing] = useState(true)
  const polling = range.live && following
  const durationSeconds = Math.round(rangeDurationMs(range) / 1000)

  // Text filters over long ranges force expensive loki aggregations, so the
  // histogram is disabled until the range is narrowed.
  const lokiLike = useLogsLokiLike()
  const histogramDisabled =
    lokiLike && !!throttledQ.trim() && durationSeconds > DAY_SECONDS
  useEffect(() => {
    if (!histogramDisabled || !shouldShowHistogramToast()) return
    popToast({
      content:
        `Histogram disabled for text filters over ranges longer than 1 day. ${
          levelsEnabled
            ? 'Select levels, which are already indexed, to identify a smaller time range to search within.'
            : 'Enable detected levels in your log settings to filter these searches efficiently by level.'
        } You can also clear the text filter or shorten the time range to restore it.`,
      severity: 'info',
      delayTimeout: 6000,
    })
  }, [histogramDisabled, levelsEnabled, popToast])

  const time = useMemo<LogTimeRange>(
    () =>
      range.live
        ? { duration: secondsToDuration(durationSeconds), reverse: false }
        : {
            after: range.start.toISOString(),
            before: range.end.toISOString(),
            reverse: false,
          },
    [range, durationSeconds]
  )

  const onRangeChange = useCallback(
    (next: TimeRange) => {
      setFollowing(true)
      setRange(next)
    },
    [setRange]
  )
  const onRangeSelect = useCallback(
    (start: Date, end: Date) => {
      setFollowing(true)
      selectWindow(start, end)
    },
    [selectWindow]
  )

  const { data, loading, error, fetchMore } = useLogAggregationQuery({
    variables: {
      clusterId,
      serviceId,
      query: throttledQ,
      limit: LOG_PAGE_SIZE,
      time,
      facets: labels,
      operator: queryOperator,
      node,
      levels,
    },
    fetchPolicy: 'cache-and-network',
    notifyOnNetworkStatusChange: true,
    pollInterval: polling ? POLL_INTERVAL : 0,
    skip: !(clusterId || serviceId),
  })
  const initialLoading = !data && loading

  const logs = useMemo(
    () => data?.logAggregation?.filter(isNonNullable) ?? [],
    [data]
  )

  const addLabel = useCallback(
    (key: string, value: string) => {
      const alreadyAdded = labels.some((l) => l.key === key)
      if (!alreadyAdded) setLabels([...labels, { key, value }])
      popToast({
        content: `Filter ${key} ${alreadyAdded ? 'already added' : 'added'}`,
        severity: alreadyAdded ? 'danger' : 'success',
        delayTimeout: 2000,
      })
    },
    [labels, popToast]
  )
  const removeLabel = useCallback(
    (key: string) => setLabels(labels.filter((l) => l.key !== key)),
    [labels, setLabels]
  )

  return (
    <MainContentWrapperSC>
      <ToolbarSC>
        <LogsQueryOperatorSelect
          size="small"
          operator={queryOperator}
          setOperator={setQueryOperator}
          shrink={0}
        />
        <Input
          small
          placeholder="Filter logs"
          startIcon={<SearchIcon size={14} />}
          value={q}
          onChange={({ target: { value } }) => setQ(value)}
          css={{ flex: '1 1 200px', minWidth: 120, maxWidth: 420 }}
        />
        {levelsEnabled && (
          <LogsLevelSelect
            size="small"
            levels={selectedLevels}
            setLevels={setLevels}
            shrink={0}
          />
        )}
        <LogsLabelsPicker
          size="small"
          logs={logs}
          clusterId={clusterId}
          serviceId={serviceId}
          node={node}
          query={throttledQ}
          time={time}
          levels={levels}
          addLabel={addLabel}
          selectedLabels={labels}
          shrink={1}
          minWidth={0}
        />
        <ToolbarEndSC>
          <TimeRangeControl
            value={range}
            now={now}
            onChange={onRangeChange}
            presets={LOG_RANGE_PRESETS}
            width={300}
          />
          <Tooltip
            label={
              histogramDisabled
                ? 'Histogram disabled for text filters over 1 day'
                : showMetricsChart
                  ? 'Hide histogram'
                  : 'Show histogram'
            }
            placement="top"
          >
            <ChartToggleSC
              type="button"
              aria-pressed={showMetricsChart && !histogramDisabled}
              disabled={histogramDisabled}
              aria-label={
                showMetricsChart ? 'Hide histogram' : 'Show histogram'
              }
              onClick={() => setShowMetricsChart((show) => !show)}
            >
              <ChartIcon size={14} />
            </ChartToggleSC>
          </Tooltip>
        </ToolbarEndSC>
      </ToolbarSC>
      <LogsLabels
        labels={labels}
        removeLabel={removeLabel}
      />
      {error ? (
        <GqlError error={error} />
      ) : (
        <Card
          height="100%"
          overflow="hidden"
        >
          <LogsBodySC>
            {showMetricsChart && !histogramDisabled && (
              <LogsMetricsChart
                clusterId={clusterId}
                serviceId={serviceId}
                node={node}
                query={throttledQ}
                time={time}
                operator={queryOperator}
                facets={labels}
                levels={levels}
                groupByLevel={levelsEnabled}
                windowSeconds={durationSeconds}
                onRangeSelect={onRangeSelect}
                pollInterval={polling ? POLL_INTERVAL : 0}
              />
            )}
            <LogsTableWrapSC>
              <LogsTable
                key={revision}
                logs={logs}
                loading={loading}
                initialLoading={initialLoading}
                fetchMore={fetchMore}
                queryLength={LOG_PAGE_SIZE}
                queryOperator={queryOperator}
                duration={secondsToDuration(durationSeconds)}
                rangeStart={range.live ? undefined : range.start}
                setFollowing={range.live ? setFollowing : undefined}
                addLabel={addLabel}
                labels={labels}
                clusterId={clusterId}
                serviceId={serviceId}
                node={node}
              />
            </LogsTableWrapSC>
          </LogsBodySC>
        </Card>
      )}
    </MainContentWrapperSC>
  )
}

// convert seconds to ISO 8601 duration string
export const secondsToDuration = (seconds: number) => {
  return `PT${seconds}S`
}

const MainContentWrapperSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.small,
  height: '100%',
  width: '100%',
}))

const ToolbarSC = styled.div(({ theme }) => ({
  alignItems: 'center',
  display: 'flex',
  flexWrap: 'wrap',
  gap: theme.spacing.small,
  minWidth: 0,
}))

const ToolbarEndSC = styled.div(({ theme }) => ({
  alignItems: 'center',
  display: 'flex',
  flexShrink: 0,
  gap: theme.spacing.xsmall,
  marginLeft: 'auto',
}))

const LogsBodySC = styled.div({
  display: 'flex',
  flexDirection: 'column',
  flex: 1,
  minHeight: 0,
  height: '100%',
  overflow: 'hidden',
})

const LogsTableWrapSC = styled.div({
  display: 'flex',
  flexDirection: 'column',
  flex: 1,
  minHeight: 0,
  position: 'relative',
  zIndex: 0,
})

const ChartToggleSC = styled.button(({ theme }) => ({
  ...theme.partials.reset.button,
  alignItems: 'center',
  backgroundColor: theme.colors['fill-one'],
  border: theme.borders.input,
  borderRadius: theme.borderRadiuses.medium,
  color: theme.colors['icon-xlight'],
  cursor: 'pointer',
  display: 'flex',
  height: 32,
  justifyContent: 'center',
  width: 32,
  '&[aria-pressed="true"]': {
    color: theme.colors['icon-light'],
  },
  '&:hover': {
    backgroundColor: theme.colors['fill-one-hover'],
  },
  '&:focus-visible': {
    outline: `1px solid ${theme.colors['border-outline-focused']}`,
  },
}))
