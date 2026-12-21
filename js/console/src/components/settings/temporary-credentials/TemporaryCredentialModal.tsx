import {
  Callout,
  Checkbox,
  Chip,
  Flex,
  FormField,
  Input,
  Modal,
  Switch,
} from '@pluralsh/design-system'
import { TagSelection } from 'components/cd/services/TagSelection'
import ClusterSelector from 'components/cd/utils/ClusterSelector'
import {
  credentialTagEntries,
  credentialTargets,
  JIT_GROUP_PREFIX,
  TARGET_LABEL,
} from 'components/temporary-credentials/temporaryCredentialUtils'
import { Actions } from 'components/utils/Actions'
import { GqlError } from 'components/utils/Alert'
import {
  bindingToBindingAttributes,
  FormBindings,
} from 'components/utils/bindings'
import LoadingIndicator from 'components/utils/LoadingIndicator'
import { ModalMountTransition } from 'components/utils/ModalMountTransition'
import {
  AllProjectsOption,
  ProjectSelect,
} from 'components/utils/ProjectSelector'
import { Body2BoldP, CaptionP } from 'components/utils/typography/Text'
import {
  PolicyBindingFragment,
  TemporaryCredentialTarget,
  TemporaryCredentialWithBindingsFragment,
  useTemporaryCredentialQuery,
  useUpsertTemporaryCredentialMutation,
} from 'generated/graphql'
import { isEmpty } from 'lodash'
import { useState } from 'react'

type Props = {
  open: boolean
  onClose: () => void
  // edits this credential, or creates one when unset
  credentialId?: string
}

export function TemporaryCredentialModal(props: Props) {
  return (
    <ModalMountTransition open={props.open}>
      <TemporaryCredentialModalInner {...props} />
    </ModalMountTransition>
  )
}

function TemporaryCredentialModalInner({ open, onClose, credentialId }: Props) {
  const { data, loading, error } = useTemporaryCredentialQuery({
    variables: { id: credentialId },
    skip: !credentialId,
    fetchPolicy: 'network-only',
  })
  const credential = data?.temporaryCredential

  if (credentialId && !credential)
    return (
      <Modal
        open={open}
        onClose={onClose}
        header="Edit temporary credential"
      >
        {loading ? (
          <LoadingIndicator />
        ) : (
          <GqlError
            header="Cannot load this temporary credential"
            error={error ?? 'Not found'}
          />
        )}
      </Modal>
    )

  return (
    <TemporaryCredentialForm
      open={open}
      onClose={onClose}
      credential={credential}
    />
  )
}

// a valid group name suffix, see TemporaryCredential's changeset
const GROUP_SUFFIX_RE = /^[a-zA-Z0-9][a-zA-Z0-9._:-]*$/
// go style durations like 30m or 1h30m
const DURATION_RE = /^(\d+h)?(\d+m)?(\d+s)?$/

type ClusterOption = { id: string; name: string }

const TARGET_HINT: Record<TemporaryCredentialTarget, string> = {
  [TemporaryCredentialTarget.Kubernetes]:
    "its group goes in a fetched token, for Kubernetes RBAC on the request's cluster",
  [TemporaryCredentialTarget.Console]:
    'its group counts in console permissions wherever you bind it (projects, clusters, stacks…) while a request lasts',
}

function TemporaryCredentialForm({
  open,
  onClose,
  credential,
}: {
  open: boolean
  onClose: () => void
  credential?: Nullable<TemporaryCredentialWithBindingsFragment>
}) {
  const editing = !!credential
  const [name, setName] = useState(credential?.name ?? '')
  const [description, setDescription] = useState(credential?.description ?? '')
  const [groupSuffix, setGroupSuffix] = useState(
    credential?.groupName.replace(JIT_GROUP_PREFIX, '') ?? ''
  )
  // follow the name until the group is edited by hand
  const [groupTouched, setGroupTouched] = useState(editing)
  const [duration, setDuration] = useState(credential?.duration ?? '1h')
  const [approvalsRequired, setApprovalsRequired] = useState(
    String(credential?.approvalsRequired ?? 1)
  )
  const [allowAdminSelfApproval, setAllowAdminSelfApproval] = useState(
    !!credential?.allowAdminSelfApproval
  )
  const [targets, setTargets] = useState<TemporaryCredentialTarget[]>(() =>
    credentialTargets(credential)
  )
  const kubernetes = targets.includes(TemporaryCredentialTarget.Kubernetes)
  const [projectId, setProjectId] = useState(credential?.projectId ?? '')
  const [tags, setTags] = useState<Record<string, string>>(() =>
    Object.fromEntries(
      credentialTagEntries(credential?.tags).map(({ name, value }) => [
        name,
        value,
      ])
    )
  )
  const [clusters, setClusters] = useState<ClusterOption[]>(
    (credential?.clusters ?? []).flatMap((tc) =>
      tc?.cluster ? [{ id: tc.cluster.id, name: tc.cluster.name }] : []
    )
  )
  const [requestBindings, setRequestBindings] = useState<
    PolicyBindingFragment[]
  >(
    (credential?.requestBindings ?? []).filter(
      Boolean
    ) as PolicyBindingFragment[]
  )
  const [approveBindings, setApproveBindings] = useState<
    PolicyBindingFragment[]
  >(
    (credential?.approveBindings ?? []).filter(
      Boolean
    ) as PolicyBindingFragment[]
  )

  const approvals = Number(approvalsRequired)
  const groupValid = GROUP_SUFFIX_RE.test(groupSuffix)
  const durationValid = !!duration && DURATION_RE.test(duration)
  const approvalsValid =
    Number.isInteger(approvals) && approvals >= 1 && approvals <= 10
  // a kubernetes credential must be scoped by at least one of project, tags or clusters
  const scopeValid =
    !kubernetes || !!projectId || !isEmpty(tags) || !isEmpty(clusters)
  const valid =
    !!name.trim() &&
    groupValid &&
    durationValid &&
    approvalsValid &&
    !isEmpty(targets) &&
    scopeValid

  const [mutation, { loading, error }] = useUpsertTemporaryCredentialMutation({
    refetchQueries: ['TemporaryCredentials'],
    awaitRefetchQueries: true,
    onCompleted: onClose,
  })

  const submit = () =>
    mutation({
      variables: {
        attributes: {
          name: name.trim(),
          description: description.trim() || null,
          groupName: `${JIT_GROUP_PREFIX}${groupSuffix}`,
          duration,
          approvalsRequired: approvals,
          allowAdminSelfApproval,
          targets,
          // cluster scope only means something for kubernetes
          projectId: (kubernetes && projectId) || null,
          tags: kubernetes && !isEmpty(tags) ? JSON.stringify(tags) : null,
          clusters: kubernetes
            ? clusters.map(({ id }) => ({ clusterId: id }))
            : [],
          requestBindings: requestBindings.map(bindingToBindingAttributes),
          approveBindings: approveBindings.map(bindingToBindingAttributes),
        },
      },
    }).catch(() => {})

  return (
    <Modal
      open={open}
      onClose={onClose}
      size="large"
      header={
        editing
          ? `Edit temporary credential · ${credential.name}`
          : 'Create temporary credential'
      }
      actions={
        <Actions
          cancel={onClose}
          submit={valid ? submit : undefined}
          loading={loading}
          action={editing ? 'Save' : 'Create'}
        />
      }
    >
      <Flex
        direction="column"
        gap="large"
      >
        {error && (
          <GqlError
            header="Cannot save this temporary credential"
            error={error}
          />
        )}
        {editing && (
          <Callout
            severity="info"
            title="Saving cancels open requests"
          >
            Requests of this credential that are still waiting for approval, or
            approved but not yet fetched or activated, are cancelled when you
            save.
          </Callout>
        )}
        <FormField
          label="Name"
          required
          hint={editing ? "A credential's name can't change" : undefined}
        >
          <Input
            value={name}
            disabled={editing}
            onChange={(e) => {
              setName(e.target.value)
              if (!groupTouched)
                setGroupSuffix(
                  e.target.value.trim().replace(/[^a-zA-Z0-9._:-]+/g, '-')
                )
            }}
          />
        </FormField>
        <FormField label="Description">
          <Input
            value={description}
            onChange={(e) => setDescription(e.target.value)}
          />
        </FormField>
        <FormField
          label="Group"
          required
          error={!!groupSuffix && !groupValid}
          hint={
            <>
              The group never has members, so bindings to it stay inert until a
              request is fetched or activated.
              {!!groupSuffix &&
                !groupValid &&
                ' Use letters, numbers, ".", "_", ":" or "-", starting with a letter or number.'}
            </>
          }
        >
          <Input
            prefix={JIT_GROUP_PREFIX}
            value={groupSuffix}
            onChange={(e) => {
              setGroupTouched(true)
              setGroupSuffix(e.target.value.replace(JIT_GROUP_PREFIX, ''))
            }}
          />
        </FormField>
        <Flex gap="medium">
          <FormField
            label="Duration"
            required
            css={{ flex: 1 }}
            error={!durationValid}
            hint="How long a fetched or activated request lasts, e.g. 30m or 1h. The console caps it (1h by default)."
          >
            <Input
              value={duration}
              onChange={(e) => setDuration(e.target.value.trim())}
            />
          </FormField>
          <FormField
            label="Approvals required"
            required
            css={{ flex: 1 }}
            error={!approvalsValid}
            hint="Distinct approvers who must approve a request, 1 to 10."
          >
            <Input
              type="number"
              value={approvalsRequired}
              onChange={(e) => setApprovalsRequired(e.target.value)}
            />
          </FormField>
        </Flex>
        <Flex
          direction="column"
          gap="xsmall"
        >
          <Switch
            checked={allowAdminSelfApproval}
            onChange={setAllowAdminSelfApproval}
          >
            Allow admins to approve their own requests
          </Switch>
          {allowAdminSelfApproval && (
            <Callout
              severity="warning"
              title="Admins can grant themselves this access"
            >
              An admin who is also an approver could request and approve this
              credential alone, without anyone else signing off. Leave this off
              unless that's intended.
            </Callout>
          )}
        </Flex>
        <Flex
          direction="column"
          gap="xsmall"
        >
          <Body2BoldP>Grants</Body2BoldP>
          {Object.values(TemporaryCredentialTarget).map((target) => (
            <Checkbox
              key={target}
              small
              checked={targets.includes(target)}
              onChange={(e) =>
                setTargets(
                  Object.values(TemporaryCredentialTarget).filter((t) =>
                    t === target ? e.target.checked : targets.includes(t)
                  )
                )
              }
            >
              {TARGET_LABEL[target]}
              <CaptionP
                as="span"
                $color="text-xlight"
              >
                {' '}
                · {TARGET_HINT[target]}
              </CaptionP>
            </Checkbox>
          ))}
          {isEmpty(targets) && (
            <CaptionP $color="text-danger">Pick at least one.</CaptionP>
          )}
        </Flex>
        {kubernetes && (
          <Flex
            direction="column"
            gap="medium"
          >
            <Flex
              direction="column"
              gap="xxsmall"
            >
              <Body2BoldP>Which clusters it can be requested for</Body2BoldP>
              <CaptionP $color="text-light">
                Each selector you set narrows the clusters: a cluster qualifies
                only if it's in the project, has all of the tags, and is one of
                the listed clusters. Set at least one of them.
              </CaptionP>
            </Flex>
            <FormField
              label="Project"
              hint="Only clusters in this project. Leave on all projects to not filter by project."
            >
              <ProjectSelect
                allowSelectAll
                titleContent={null}
                selectedProject={projectId || AllProjectsOption.id}
                setSelectedProject={(id) =>
                  setProjectId(id === AllProjectsOption.id ? '' : id)
                }
              />
            </FormField>
            <FormField
              label="Cluster tags"
              hint="Only clusters that have all of these tags."
            >
              <TagSelection
                tags={tags}
                setTags={setTags}
              />
            </FormField>
            <ClusterField
              clusters={clusters}
              setClusters={setClusters}
            />
          </Flex>
        )}
        <Flex
          direction="column"
          gap="small"
        >
          <Body2BoldP>Who can request it</Body2BoldP>
          <FormBindings
            bindings={requestBindings}
            setBindings={setRequestBindings}
            hints={{
              user: 'Users who can request this credential',
              group: 'Groups whose members can request this credential',
            }}
          />
        </Flex>
        <Flex
          direction="column"
          gap="small"
        >
          <Body2BoldP>Who can approve requests</Body2BoldP>
          <FormBindings
            bindings={approveBindings}
            setBindings={setApproveBindings}
            hints={{
              user: 'Users who can approve requests of this credential',
              group: 'Groups whose members can approve requests',
            }}
          />
        </Flex>
      </Flex>
    </Modal>
  )
}

function ClusterField({
  clusters,
  setClusters,
}: {
  clusters: ClusterOption[]
  setClusters: (clusters: ClusterOption[]) => void
}) {
  return (
    <FormField
      label="Clusters"
      hint="Only these clusters, within the project and tags if set."
    >
      <Flex
        direction="column"
        gap="small"
      >
        <ClusterSelector
          clusterId={null}
          allowDeselect={false}
          placeholder="Add a cluster"
          onClusterChange={(cluster) => {
            if (!cluster || clusters.some(({ id }) => id === cluster.id)) return
            setClusters([...clusters, { id: cluster.id, name: cluster.name }])
          }}
        />
        {clusters.length === 0 ? (
          <CaptionP $color="text-xlight">No clusters yet</CaptionP>
        ) : (
          <Flex
            gap="xsmall"
            wrap="wrap"
          >
            {clusters.map((cluster) => (
              <Chip
                key={cluster.id}
                size="small"
                closeButton
                clickable
                onClick={() =>
                  setClusters(clusters.filter(({ id }) => id !== cluster.id))
                }
              >
                {cluster.name}
              </Chip>
            ))}
          </Flex>
        )}
      </Flex>
    </FormField>
  )
}
