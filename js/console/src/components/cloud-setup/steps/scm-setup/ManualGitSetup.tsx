import { Button, Chip, Flex, StatusIpIcon } from '@pluralsh/design-system'
import { useUpdateState } from 'components/hooks/useUpdateState'
import { sanitizeScmAttributes } from 'components/self-service/pr/scm/CreateScmConnection'
import { ScmConnectionForm } from 'components/self-service/pr/scm/EditScmConnection'
import { Body1P } from 'components/utils/typography/Text'
import {
  ScmConnectionAttributes,
  ScmType,
  useCreateScmConnectionMutation,
} from 'generated/graphql'
import { ScmConnectionDocument } from 'generated/graphql-documents'
import { useTheme } from 'styled-components'

// the canonical SCM connection Plural's own automation uses
export const PLURAL_SCM_CONNECTION = 'plural'

// Creates the canonical GitHub connection from the user's own access token.
export function ManualSetup({ onCreated }: { onCreated?: () => void }) {
  const { spacing } = useTheme()

  const { state: formState, update: updateFormState } =
    useUpdateState<ScmConnectionAttributes>({
      type: ScmType.Github,
      name: PLURAL_SCM_CONNECTION,
    })

  const [createScmConnection, { loading, error }] =
    useCreateScmConnectionMutation({
      // the provider and name are fixed whatever the form holds
      variables: {
        attributes: sanitizeScmAttributes({
          ...formState,
          type: ScmType.Github,
          name: PLURAL_SCM_CONNECTION,
          github: null,
        }),
      },
      awaitRefetchQueries: true,
      refetchQueries: [
        {
          query: ScmConnectionDocument,
          variables: { name: PLURAL_SCM_CONNECTION },
        },
      ],
      onCompleted: () => onCreated?.(),
    })

  const allowSubmit = !!formState.token?.trim()

  return (
    <Flex
      direction="column"
      gap="medium"
    >
      <Body1P>
        Paste a GitHub personal access token for an account that can read your
        repositories and open pull requests (a fine-grained token with Contents
        and Pull requests read and write, or a classic token with the repo
        scope). For Plural to also create your organization webhook in the next
        step, give it organization Webhooks read and write (fine-grained) or the
        admin:org_hook scope (classic). Otherwise you can add the webhook in
        GitHub yourself.
      </Body1P>
      <ScmConnectionForm
        readOnlyName
        readOnlyType
        type="create"
        formState={formState}
        updateFormState={updateFormState}
        error={error}
      />
      <Flex
        justify="space-between"
        width="100%"
        marginTop={spacing.xsmall}
      >
        <Chip
          size="large"
          severity="warning"
          icon={<StatusIpIcon />}
        >
          Git connection pending
        </Chip>
        <Button
          onClick={() => createScmConnection()}
          disabled={!allowSubmit}
          loading={loading}
        >
          Create SCM Connection
        </Button>
      </Flex>
    </Flex>
  )
}
