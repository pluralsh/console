import {
  Button,
  Flex,
  FormField,
  ListBoxItem,
  Modal,
  Select,
  Switch,
} from '@pluralsh/design-system'
import { GqlError } from 'components/utils/Alert'
import { Confirm } from 'components/utils/Confirm'
import { RectangleSkeleton } from 'components/utils/SkeletonLoaders'
import {
  Body1P,
  Body2P,
  CaptionP,
  Title2H1,
} from 'components/utils/typography/Text'
import {
  AgentCredentialKind,
  DevboxAgentType,
  DevboxInstanceFragment,
  DevboxSnapshotFidelity,
  DevboxSnapshotStatus,
  DevboxTinyFragment,
  useCreateDevboxInstanceMutation,
  useDeleteDevboxSnapshotMutation,
  useRestoreDevboxSnapshotMutation,
  useWorkbenchDevboxesQuery,
  useWorkbenchDevboxSnapshotsQuery,
} from 'generated/graphql'
import { ReactNode, useMemo, useState } from 'react'
import { Link, useNavigate, useSearchParams } from 'react-router-dom'
import {
  getWorkbenchDevboxInstanceAbsPath,
  getWorkbenchEditDevboxesAbsPath,
  WORKBENCH_DEVBOX_START_BOX_QUERY_PARAM,
  WORKBENCH_DEVBOX_START_SNAPSHOT_QUERY_PARAM,
} from 'routes/workbenchesRoutesConsts'
import styled from 'styled-components'
import { mapExistingNodes } from 'utils/graphql'
import { isNonNullable } from 'utils/isNonNullable'
import { WorkbenchEmptyState } from '../../common/WorkbenchEmptyState'
import {
  AGENT_PROVIDER,
  AI_SUBSCRIPTIONS_ABS_PATH,
  PROVIDER_PLAN,
  isUsableCredential,
  personalPlans,
  useAgentCredentials,
  useWorkbenchAllowsSubscriptions,
} from './devboxCredentials'
import { devboxSizing } from './devboxSizing'
import {
  agentLabel,
  DevboxBilling,
  findAgent,
  defaultStartValues,
  toInstanceAttributes,
  validateStartValues,
} from './devboxStartForm'
import { NEW_SESSION } from './devboxThreads'
import { DevboxLaunchPreview, isLaunchPreview } from './DevboxLaunchPreview'

const FRESH_START = 'fresh'

const DESCRIPTION =
  "A cloud dev machine with this workbench's tools, your repositories and a coding agent."

// the form starting an instance: a modal over the instance list when `onClose` is given, else a page of its own
// (only the dev-only launch preview uses that, since its preview needs the whole content area)
export function DevboxNewInstance({
  workbenchId,
  onClose,
}: {
  workbenchId: string
  onClose?: () => void
}) {
  const navigate = useNavigate()
  const [params, setParams] = useSearchParams()
  const [deleting, setDeleting] = useState(false)
  const preview = isLaunchPreview(params)
  const [previewing, setPreviewing] = useState(false)
  // the "use my personal subscriptions" switch, once the owner flips it; until then it follows their default plans
  const [agyChoice, setAgyChoice] = useState<{
    boxId: string
    mode: DevboxBilling
  }>()
  const [usePlansChoice, setUsePlans] = useState<Nullable<boolean>>(null)

  const { data, loading, error } = useWorkbenchDevboxesQuery({
    variables: { id: workbenchId },
    skip: !workbenchId,
    fetchPolicy: 'cache-and-network',
  })
  const { data: snapshotsData } = useWorkbenchDevboxSnapshotsQuery({
    variables: { id: workbenchId },
    skip: !workbenchId,
    fetchPolicy: 'cache-and-network',
  })
  const boxes = useMemo(
    () => (data?.workbench?.devboxes ?? []).filter(isNonNullable),
    [data]
  )
  const snapshots = mapExistingNodes(
    snapshotsData?.workbench?.devboxSnapshots
  ).filter((s) => s.status === DevboxSnapshotStatus.Ready)

  const snapshotId = params.get(WORKBENCH_DEVBOX_START_SNAPSHOT_QUERY_PARAM)
  const snapshot = snapshots.find((s) => s.id === snapshotId)
  const boxId =
    snapshot?.devbox?.id ?? params.get(WORKBENCH_DEVBOX_START_BOX_QUERY_PARAM)
  const box = boxes.find((b) => b.id === boxId) ?? boxes[0]
  const boxSnapshots = snapshots.filter((s) => s.devbox?.id === box?.id)

  const setSelection = (devboxId: Nullable<string>, snapshot?: string) =>
    setParams(
      (prev) => {
        const next = new URLSearchParams(prev)
        if (devboxId) next.set(WORKBENCH_DEVBOX_START_BOX_QUERY_PARAM, devboxId)
        if (snapshot)
          next.set(WORKBENCH_DEVBOX_START_SNAPSHOT_QUERY_PARAM, snapshot)
        else next.delete(WORKBENCH_DEVBOX_START_SNAPSHOT_QUERY_PARAM)
        return next
      },
      { replace: true }
    )

  const credentials = useAgentCredentials()
  const allowsSubscriptions = useWorkbenchAllowsSubscriptions(workbenchId)
  const onStarted = (id: Nullable<string>) =>
    id &&
    navigate(
      getWorkbenchDevboxInstanceAbsPath({
        workbenchId,
        instanceId: id,
        threadId: NEW_SESSION,
      })
    )
  const [create, createState] = useCreateDevboxInstanceMutation({
    onCompleted: (d) => onStarted(d.createDevboxInstance?.id),
  })
  const [restore, restoreState] = useRestoreDevboxSnapshotMutation({
    onCompleted: (d) => onStarted(d.restoreDevboxSnapshot?.id),
  })
  const [deleteSnapshot, deleteState] = useDeleteDevboxSnapshotMutation({
    refetchQueries: ['WorkbenchDevboxSnapshots'],
    awaitRefetchQueries: true,
    onCompleted: () => {
      setDeleting(false)
      setSelection(box?.id)
    },
  })

  // one switch for every agent with a linked plan, rather than one per agent
  const plans = personalPlans(box, credentials.credentials)
  const usePlans =
    allowsSubscriptions &&
    !!plans.covered.length &&
    (usePlansChoice ?? plans.defaultOn)
  const agy = findAgent(box, DevboxAgentType.Agy)
  const personalAgy =
    allowsSubscriptions &&
    !snapshotId &&
    !!agy?.subscriptionModels?.some(isNonNullable)
  const hasKey = credentials.credentials.some(
    (c) => c.kind === AgentCredentialKind.GeminiApiKey && isUsableCredential(c)
  )
  const agyMode =
    personalAgy && agyChoice?.boxId === box?.id
      ? (agyChoice?.mode ?? 'proxy')
      : 'proxy'
  const values = {
    ...defaultStartValues(
      box,
      data?.workbench?.configuration?.coding?.repositories,
      // explicit either way: with no entry the server falls back to the plan marked default, so switching it off
      // has to say proxy
      {
        ...Object.fromEntries(
          allowsSubscriptions
            ? plans.covered.map((a) => [
                a,
                usePlans ? ('subscription' as const) : ('proxy' as const),
              ])
            : []
        ),
        ...(personalAgy ? { [DevboxAgentType.Agy]: agyMode } : {}),
      }
    ),
    snapshotId: snapshot?.id,
  }
  const invalid =
    agyMode === 'api_key' && !hasKey
      ? 'Link a Gemini API key before starting.'
      : Object.values(validateStartValues(values, box)).find(Boolean)

  const start = () => {
    if (preview) return setPreviewing(true)
    if (invalid) return
    const attributes = toInstanceAttributes(values)
    if (snapshot) {
      const { snapshotId: _s, devboxId: _d, ...rest } = attributes
      restore({ variables: { id: snapshot.id, attributes: rest } })
    } else create({ variables: { workbenchId, attributes } })
  }

  const mutationError = createState.error ?? restoreState.error
  const confirmDelete = (
    <Confirm
      open={deleting}
      close={() => setDeleting(false)}
      destructive
      label="Delete"
      loading={deleteState.loading}
      error={deleteState.error}
      submit={() =>
        snapshot && deleteSnapshot({ variables: { id: snapshot.id } })
      }
      title="Delete snapshot"
      text={`Delete ${snapshot?.name || 'this snapshot'}? Instances can no longer be started from it.`}
    />
  )
  const launchButton = (
    <Button
      loading={createState.loading || restoreState.loading}
      disabled={!!invalid && !preview}
      onClick={start}
    >
      Launch instance
    </Button>
  )
  const attachButton = (
    <Button
      as={Link}
      to={getWorkbenchEditDevboxesAbsPath(workbenchId)}
      {...(onClose ? {} : { small: true })}
    >
      Attach devbox
    </Button>
  )
  const fields = (
    <>
      {mutationError && <GqlError error={mutationError} />}
      <FormField
        label="Devbox"
        error={!!invalid}
        hint={invalid ?? (box ? boxDescription(box) : undefined)}
      >
        <Select
          label="Pick a devbox"
          selectedKey={box?.id ?? null}
          onSelectionChange={(key) => setSelection(`${key}`)}
        >
          {boxes.map((b) => (
            <ListBoxItem
              key={b.id}
              label={b.name}
              description={boxDescription(b)}
            />
          ))}
        </Select>
      </FormField>
      {!!boxSnapshots.length && (
        <FormField
          label="Snapshot"
          hint={
            snapshot?.fidelity === DevboxSnapshotFidelity.Filesystem
              ? 'Restores files only; processes and agent memory start fresh'
              : undefined
          }
        >
          <Flex
            gap="small"
            align="center"
          >
            <SelectWrapSC>
              <Select
                label="Fresh start"
                selectedKey={snapshot?.id ?? FRESH_START}
                onSelectionChange={(key) =>
                  setSelection(
                    box?.id,
                    key === FRESH_START ? undefined : `${key}`
                  )
                }
              >
                {[
                  <ListBoxItem
                    key={FRESH_START}
                    label="Fresh start"
                  />,
                  ...boxSnapshots.map((s) => (
                    <ListBoxItem
                      key={s.id}
                      label={s.name || s.id.slice(0, 8)}
                      description={
                        s.instance?.name ? `from ${s.instance.name}` : undefined
                      }
                    />
                  )),
                ]}
              </Select>
            </SelectWrapSC>
            {snapshot && (
              <Button
                small
                tertiary
                destructive
                onClick={() => setDeleting(true)}
              >
                Delete
              </Button>
            )}
          </Flex>
        </FormField>
      )}
      {personalAgy && box && (
        <FormField label="Antigravity billing">
          <Select
            label="Antigravity billing"
            selectedKey={agyMode}
            onSelectionChange={(key) =>
              setAgyChoice({ boxId: box.id, mode: key as DevboxBilling })
            }
          >
            <ListBoxItem
              key="proxy"
              label="Plural AI proxy"
            />
            <ListBoxItem
              key="subscription"
              label="Google account"
            />
            <ListBoxItem
              key="api_key"
              label="Gemini API key"
            />
          </Select>
          {agyMode !== 'proxy' && (
            <CaptionP $color="text-light">
              Only you can use this instance. Snapshots are disabled. Usage
              bypasses the workbench budget.
              {agyMode === 'subscription' ? (
                <>
                  {' '}
                  After launch, sign in with a personal or eligible Google
                  Workspace account. Workspace usage may be billed to your
                  organization.
                </>
              ) : (
                !hasKey && (
                  <>
                    {' '}
                    <Link to={AI_SUBSCRIPTIONS_ABS_PATH}>
                      Link a Gemini API key
                    </Link>{' '}
                    before starting.
                  </>
                )
              )}
            </CaptionP>
          )}
        </FormField>
      )}
      {allowsSubscriptions &&
        !!(plans.covered.length || plans.uncovered.length) && (
          <Flex
            direction="column"
            gap="xxsmall"
          >
            <Switch
              checked={usePlans}
              disabled={!plans.covered.length}
              onChange={setUsePlans}
            >
              Use my personal subscriptions
            </Switch>
            <CaptionP $color="text-xlight">
              <PersonalPlansCaption
                plans={plans}
                on={usePlans}
              />
            </CaptionP>
          </Flex>
        )}
    </>
  )
  const loadingSkeleton = (
    <RectangleSkeleton
      $height={240}
      $width="100%"
    />
  )
  const noDevboxes =
    'A devbox is the environment coding agents work in. Attach one to this workbench to start instances.'

  if (onClose) {
    let body: ReactNode = fields
    if (!data && loading) body = loadingSkeleton
    else if (!boxes.length)
      body = (
        <>
          {error && <GqlError error={error} />}
          <Body2P $color="text-light">
            No devboxes attached. {noDevboxes}
          </Body2P>
        </>
      )
    return (
      <Modal
        open
        onClose={onClose}
        header="Start a devbox"
        actions={
          <Flex gap="small">
            <Button
              secondary
              onClick={onClose}
            >
              Cancel
            </Button>
            {!data && loading
              ? null
              : boxes.length
                ? launchButton
                : attachButton}
          </Flex>
        }
      >
        <ModalFormSC>
          <Body2P $color="text-light">{DESCRIPTION}</Body2P>
          {body}
        </ModalFormSC>
        {confirmDelete}
      </Modal>
    )
  }

  if (previewing)
    return (
      <PreviewSC>
        <DevboxLaunchPreview
          name="merry-wolf"
          devbox={box as DevboxInstanceFragment['devbox']}
          onBack={() => setPreviewing(false)}
        />
      </PreviewSC>
    )

  if (!data && loading) return <CenterSC>{loadingSkeleton}</CenterSC>

  // fills the content area like the other workbench tabs' empty states; the
  // narrow centred column is only for the new instance form
  if (!boxes.length)
    return (
      <>
        {error && <GqlError error={error} />}
        <WorkbenchEmptyState
          message="No devboxes attached"
          description={noDevboxes}
        >
          {attachButton}
        </WorkbenchEmptyState>
      </>
    )

  return (
    <CenterSC>
      <FormSC>
        <HeadingSC>
          <Title2H1>Start a devbox</Title2H1>
          <Body1P $color="text-light">{DESCRIPTION}</Body1P>
        </HeadingSC>
        {fields}
        {launchButton}
      </FormSC>
      {confirmDelete}
    </CenterSC>
  )
}

function boxDescription(
  box: Pick<DevboxTinyFragment, 'resources' | 'cluster'>
) {
  return [devboxSizing(box.resources), box.cluster?.name]
    .filter(Boolean)
    .join(' · ')
}

const CenterSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  justifyContent: 'center',
  gap: theme.spacing.small,
  width: '100%',
  maxWidth: 520,
  height: '100%',
  margin: '0 auto',
  padding: theme.spacing.large,
  boxSizing: 'border-box',
}))

// the instance page's room, so the preview's new session screen sizes as it
// does there rather than in the form's narrow column
const PreviewSC = styled.div(({ theme }) => ({
  width: '100%',
  height: '100%',
  padding: theme.spacing.large,
  boxSizing: 'border-box',
}))

const FormSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.large,
  width: '100%',
  maxWidth: 440,
  margin: '0 auto',
}))

const ModalFormSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.large,
}))

const HeadingSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  gap: theme.spacing.xsmall,
}))

const SelectWrapSC = styled.div({ flex: 1 })

// what the switch does on this box: which agents run on which plan, and which stay on the proxy for want of one
function PersonalPlansCaption({
  plans,
  on,
}: {
  plans: ReturnType<typeof personalPlans>
  on: boolean
}) {
  const planOf = (agent: DevboxAgentType) => {
    const provider = AGENT_PROVIDER[agent]
    return provider ? PROVIDER_PLAN[provider] : 'plan'
  }
  const link = (
    <Link to={AI_SUBSCRIPTIONS_ABS_PATH}>link one in your profile</Link>
  )
  if (!plans.covered.length)
    return (
      <>
        To run {plans.uncovered.map(agentLabel).join(' or ')} on your own{' '}
        {plans.uncovered.map(planOf).join(' or ')}, {link}.
      </>
    )
  return (
    <>
      {on
        ? `Runs ${plans.covered.map((a) => `${agentLabel(a)} on your ${planOf(a)}`).join(' and ')}.`
        : 'Agents run on the Plural AI proxy.'}
      {!!plans.uncovered.length && (
        <>
          {' '}
          {plans.uncovered.map(agentLabel).join(' and ')} stay
          {plans.uncovered.length === 1 ? 's' : ''} on the proxy until you link
          a {plans.uncovered.map(planOf).join(' or ')}: {link}.
        </>
      )}
    </>
  )
}
