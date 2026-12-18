import {
  Button,
  Callout,
  Card,
  CardTab,
  CardTabs,
  ClaudeLogoIcon,
  GeminiLogoIcon,
  OpenAILogoIcon,
  Chip,
  Code,
  Flex,
  FormField,
  ListBoxItem,
  Select,
  Switch,
  useSetBreadcrumbs,
} from '@pluralsh/design-system'
import { ApolloError } from '@apollo/client'
import { InputRevealer } from 'components/cd/providers/InputRevealer'
import { GqlError } from 'components/utils/Alert'
import { FileDrop, FileDropFile } from 'components/utils/FileDrop'
import { FillLevelDiv } from 'components/utils/FillLevelDiv'
import { Confirm } from 'components/utils/Confirm'
import LoadingIndicator from 'components/utils/LoadingIndicator'
import { useSimpleToast } from 'components/utils/SimpleToastContext'
import {
  Body2BoldP,
  CaptionP,
  Subtitle2H1,
} from 'components/utils/typography/Text'
import {
  AgentCredential,
  AgentCredentialsApi,
  LinkAgentCredentialAttributes,
  PROVIDER_PLAN,
  useAgentCredentials,
} from 'components/workbenches/workbench/devboxes/devboxCredentials'
import dayjs from 'dayjs'
import {
  AgentCredentialKind,
  AgentCredentialProvider,
  AgentCredentialStatus,
} from 'generated/graphql'
import { ReactNode, useState } from 'react'
import { fromNow } from 'utils/datetime'
import { PROFILE_BREADCRUMBS } from '../MyProfile'
import {
  ACCESS_TOKEN_EXPIRY_DAYS,
  credentialWarning,
  stripWhitespace,
  validateClaudeToken,
  validateCodexAccessToken,
  validateCodexAuthJson,
} from './aiSubscriptionValidation'

const breadcrumbs = [...PROFILE_BREADCRUMBS, { label: 'ai subscriptions' }]

const PROVIDER_AGENT: Record<AgentCredentialProvider, string> = {
  [AgentCredentialProvider.Agy]: 'Antigravity CLI',
  [AgentCredentialProvider.Claude]: 'Claude Code',
  [AgentCredentialProvider.Codex]: 'Codex',
}

const KIND_LABELS: Record<AgentCredentialKind, string> = {
  [AgentCredentialKind.GeminiApiKey]: 'API key',
  [AgentCredentialKind.ClaudeOauthToken]: 'setup token',
  [AgentCredentialKind.CodexChatgptAuth]: 'ChatGPT login',
  [AgentCredentialKind.CodexAccessToken]: 'access token',
}

export function AiSubscriptions() {
  useSetBreadcrumbs(breadcrumbs)
  const api = useAgentCredentials()
  if (api.error) return <GqlError error={api.error} />
  if (api.loading) return <LoadingIndicator />
  return <AiSubscriptionsView api={api} />
}

type LinkTab = 'claude' | 'chatgpt' | 'gemini'

const LINK_TABS: { key: LinkTab; label: string; icon: ReactNode }[] = [
  { key: 'claude', label: 'Claude', icon: <ClaudeLogoIcon fullColor /> },
  { key: 'chatgpt', label: 'ChatGPT', icon: <OpenAILogoIcon fullColor /> },
  { key: 'gemini', label: 'Gemini', icon: <GeminiLogoIcon fullColor /> },
]

export function AiSubscriptionsView({ api }: { api: AgentCredentialsApi }) {
  const [tab, setTab] = useState<LinkTab>('claude')
  return (
    <Flex
      direction="column"
      gap="large"
    >
      <LinkedCredentials api={api} />
      <CaptionP $color="text-light">
        Link your Claude plan, ChatGPT plan or Gemini API key here. For
        Antigravity CLI, you can also choose Personal Google account when
        starting a devbox, then sign in with Google from the devbox chat.
      </CaptionP>
      <Card
        css={{ padding: 24 }}
        tabs={
          <CardTabs>
            {LINK_TABS.map(({ key, label, icon }) => (
              <CardTab
                key={key}
                active={tab === key}
                onClick={() => setTab(key)}
              >
                <Flex
                  gap="xsmall"
                  align="center"
                >
                  {icon}
                  {label}
                </Flex>
              </CardTab>
            ))}
          </CardTabs>
        }
      >
        {tab === 'claude' && (
          <LinkClaude
            api={api}
            bare
          />
        )}
        {tab === 'chatgpt' && (
          <LinkChatGpt
            api={api}
            bare
          />
        )}
        {tab === 'gemini' && (
          <LinkGeminiKey
            api={api}
            bare
          />
        )}
      </Card>
    </Flex>
  )
}

function LinkedCredentials({ api }: { api: AgentCredentialsApi }) {
  const { popToast } = useSimpleToast()
  const [removing, setRemoving] = useState<Nullable<AgentCredential>>(null)
  const [removeError, setRemoveError] = useState<Nullable<ApolloError>>(null)
  const [busy, setBusy] = useState<Nullable<string>>(null)
  if (!api.credentials.length) return null
  return (
    <Card css={{ padding: 24 }}>
      <Flex
        direction="column"
        gap="medium"
      >
        <Subtitle2H1>Linked</Subtitle2H1>
        <div
          css={{
            display: 'grid',
            gridTemplateColumns: '1fr auto auto auto',
            alignItems: 'center',
            columnGap: 16,
            rowGap: 16,
          }}
        >
          {api.credentials.map((c) => {
            const warning = credentialWarning(c)
            return (
              <div
                key={c.id}
                css={{ display: 'contents' }}
              >
                <Flex direction="column">
                  <Body2BoldP>
                    {c.label ||
                      `${PROVIDER_PLAN[c.provider]}${c.plan ? ` (${c.plan})` : ''}`}
                  </Body2BoldP>
                  <CaptionP $color="text-xlight">
                    {[
                      `${PROVIDER_AGENT[c.provider]} · ${KIND_LABELS[c.kind]}`,
                      c.email,
                      c.expiresAt &&
                        `expires ${dayjs(c.expiresAt).format('MMM D, YYYY')}`,
                      c.lastUsedAt && `last used ${fromNow(c.lastUsedAt)}`,
                    ]
                      .filter(Boolean)
                      .join(' · ')}
                  </CaptionP>
                  {warning && (
                    <CaptionP
                      $color={
                        warning.severity === 'danger'
                          ? 'text-danger'
                          : 'text-warning'
                      }
                    >
                      {warning.message}
                    </CaptionP>
                  )}
                </Flex>
                <div css={{ whiteSpace: 'nowrap' }}>
                  {c.provider !== AgentCredentialProvider.Agy && (
                    <Switch
                      size="small"
                      checked={!!c.defaultBilling}
                      disabled={busy === c.id}
                      onChange={(enabled) => {
                        setBusy(c.id)
                        api
                          .setDefaultBilling(c.provider, enabled)
                          .catch((e) =>
                            popToast({
                              content: (e as Error).message,
                              severity: 'danger',
                            })
                          )
                          .then(() => setBusy(null))
                      }}
                    >
                      Default for new instances
                    </Switch>
                  )}
                </div>
                <Chip
                  size="small"
                  severity={
                    c.status === AgentCredentialStatus.Valid
                      ? warning
                        ? 'warning'
                        : 'success'
                      : 'danger'
                  }
                >
                  {c.status.toLowerCase()}
                </Chip>
                <Button
                  xsmall
                  destructive
                  onClick={() => setRemoving(c)}
                >
                  Remove
                </Button>
              </div>
            )
          })}
        </div>
      </Flex>
      <Confirm
        open={!!removing}
        close={() => {
          setRemoving(null)
          setRemoveError(null)
        }}
        destructive
        label="Remove"
        title="Remove credential"
        error={removeError ?? undefined}
        text={
          removing?.provider === AgentCredentialProvider.Agy
            ? 'Antigravity instances using this key will lose access. Removing it here leaves the key active at Google.'
            : removing?.provider === AgentCredentialProvider.Claude
              ? 'Plural stops using this token, but it stays valid at Anthropic until it expires. Treat it like a password.'
              : 'Plural stops using this login. Running instances on it fail auth until you relink or switch them to the AI proxy.'
        }
        submit={() => {
          if (!removing) return
          api
            .remove(removing.id)
            .then(() => setRemoving(null))
            .catch((e) => setRemoveError(e as ApolloError))
        }}
      />
    </Card>
  )
}

function useLink(api: AgentCredentialsApi) {
  const { popToast } = useSimpleToast()
  const [saving, setSaving] = useState(false)
  const [error, setError] = useState<Nullable<string>>(null)
  const link = (attrs: LinkAgentCredentialAttributes, onDone: () => void) => {
    setSaving(true)
    setError(null)
    api
      .link(attrs)
      .then(() => {
        popToast({ content: 'Linked and verified', severity: 'success' })
        onDone()
      })
      .catch((e) => setError((e as Error).message))
      .then(() => setSaving(false))
  }
  return { link, saving, error }
}

type LinkFormProps = {
  api: AgentCredentialsApi
  /** called once the credential is linked and verified */
  onLinked?: () => void
  /** renders without its card and heading, eg inside a modal */
  bare?: boolean
}

// the profile page's cards, or the form alone inside a modal
function LinkFormFrame({
  title,
  bare,
  children,
}: {
  title: string
  bare?: boolean
  children: ReactNode
}) {
  const body = (
    <Flex
      direction="column"
      gap="medium"
    >
      {!bare && <Subtitle2H1>{title}</Subtitle2H1>}
      {children}
    </Flex>
  )
  return bare ? body : <Card css={{ padding: 24 }}>{body}</Card>
}

function LinkGeminiKey({ api, bare }: LinkFormProps) {
  const [key, setKey] = useState('')
  const { link, saving, error } = useLink(api)
  return (
    <LinkFormFrame
      title="Link Gemini API key"
      bare={bare}
    >
      <CaptionP $color="text-light">
        Use a Google AI Studio key restricted to the Gemini API. Choose this key
        when starting a devbox to bill Antigravity directly to your Google
        project. Linking another key replaces this one for active instances.
      </CaptionP>
      <FormField label="Gemini API key">
        <InputRevealer
          inputProps={{ autoComplete: 'off', spellCheck: false }}
          placeholder="Google AI Studio API key"
          value={key}
          onChange={(e) => setKey(e.currentTarget.value.trim())}
        />
      </FormField>
      {error && <CaptionP $color="text-danger">{error}</CaptionP>}
      <Button
        small
        css={{ alignSelf: 'flex-start' }}
        disabled={!/^[A-Za-z0-9_.-]{20,256}$/.test(key)}
        loading={saving}
        onClick={() =>
          link({ kind: AgentCredentialKind.GeminiApiKey, secret: key }, () =>
            setKey('')
          )
        }
      >
        Link Gemini key
      </Button>
    </LinkFormFrame>
  )
}

export function LinkClaude({ api, onLinked, bare }: LinkFormProps) {
  const [token, setToken] = useState('')
  const [touched, setTouched] = useState(false)
  const { link, saving, error } = useLink(api)
  const invalid = validateClaudeToken(token)
  return (
    <LinkFormFrame
      title="Link Claude"
      bare={bare}
    >
      <CaptionP $color="text-light">
        Pro, Max, Team or Enterprise. On a machine with a browser, run this,
        approve the sign-in, and copy the token it prints (it isn't saved
        anywhere). It lasts a year and Anthropic can't revoke it. Linking again
        replaces the stored token.
      </CaptionP>
      <Code language="sh">claude setup-token</Code>
      <FormField
        label="Token"
        error={touched && !!invalid}
        hint={touched ? (invalid ?? undefined) : undefined}
      >
        {/* a terminal wraps the long token across lines, so a copy of it picks up newlines and spaces: they're
              dropped as it's pasted, since tokens never contain whitespace */}
        <InputRevealer
          inputProps={{ autoComplete: 'off', spellCheck: false }}
          placeholder="sk-ant-oat01-…"
          value={token}
          onChange={(e) => setToken(stripWhitespace(e.currentTarget.value))}
          onBlur={() => setTouched(true)}
        />
      </FormField>
      {error && <CaptionP $color="text-danger">{error}</CaptionP>}
      <Button
        small
        css={{ alignSelf: 'flex-start' }}
        disabled={!!invalid}
        loading={saving}
        onClick={() =>
          link(
            {
              kind: AgentCredentialKind.ClaudeOauthToken,
              secret: token,
            },
            () => {
              setToken('')
              setTouched(false)
              onLinked?.()
            }
          )
        }
      >
        Save
      </Button>
    </LinkFormFrame>
  )
}

export function LinkChatGpt({ api, onLinked, bare }: LinkFormProps) {
  const [mode, setMode] = useState<'auth_json' | 'access_token'>('auth_json')
  const [authJson, setAuthJson] =
    useState<Nullable<{ name: string; text: string }>>(null)
  const [token, setToken] = useState('')
  const [expiryDays, setExpiryDays] = useState(30)
  const { link, saving, error } = useLink(api)
  const invalid =
    mode === 'auth_json'
      ? authJson
        ? validateCodexAuthJson(authJson.text)
        : 'Upload auth.json'
      : validateCodexAccessToken(token)

  return (
    <LinkFormFrame
      title="Link ChatGPT for Codex"
      bare={bare}
    >
      <Flex gap="xsmall">
        <Button
          small
          secondary={mode !== 'auth_json'}
          onClick={() => setMode('auth_json')}
        >
          auth.json (Plus, Pro, Business)
        </Button>
        <Button
          small
          secondary={mode !== 'access_token'}
          onClick={() => setMode('access_token')}
        >
          Access token (Enterprise)
        </Button>
      </Flex>
      {mode === 'auth_json' ? (
        <>
          <Callout
            severity="warning"
            title="Use a dedicated login"
          >
            Don't upload the auth.json your laptop uses. Refresh tokens rotate,
            so a shared login signs one side out.
          </Callout>
          <Code language="sh">
            {`# a throwaway login folder in your home directory, so this login isn't your laptop's
export CODEX_HOME="$HOME/codex-plural-login"
mkdir -p "$CODEX_HOME"
printf 'cli_auth_credentials_store = "file"\\n' > "$CODEX_HOME/config.toml"
codex login   # or: codex login --device-auth`}
          </Code>
          <CaptionP $color="text-light">
            Then drop <b>codex-plural-login/auth.json</b> from your home folder
            below (in Finder, ⌘⇧H opens your home folder). Once it's linked,
            delete the folder: <code>rm -rf ~/codex-plural-login</code>
          </CaptionP>
          <FormField
            label="auth.json"
            error={!!authJson && !!invalid}
            hint={authJson ? (invalid ?? undefined) : undefined}
          >
            <FillLevelDiv fillLevel={1}>
              <FileDrop
                accept={{ 'application/json': ['.json'] }}
                multiple={false}
                onDrop={async ([file]) =>
                  setAuthJson(
                    file ? { name: file.name, text: await file.text() } : null
                  )
                }
                messages={{
                  default: 'Drop auth.json here, or click to choose it',
                  reject: 'Upload the auth.json file Codex wrote',
                }}
                error={!!authJson && !!invalid}
                files={
                  !!authJson && [
                    <FileDropFile
                      key="file"
                      label={authJson.name}
                      onClear={() => setAuthJson(null)}
                    />,
                  ]
                }
              />
            </FillLevelDiv>
          </FormField>
        </>
      ) : (
        <>
          <CaptionP $color="text-light">
            Once a workspace admin enables access tokens, create one at
            chatgpt.com/admin/access-tokens and paste it with the expiry you
            chose. Console warns before it expires.
          </CaptionP>
          <Flex gap="medium">
            <FormField
              label="Access token"
              css={{ flex: 1 }}
            >
              <InputRevealer
                inputProps={{ autoComplete: 'off', spellCheck: false }}
                value={token}
                onChange={(e) =>
                  setToken(stripWhitespace(e.currentTarget.value))
                }
              />
            </FormField>
            <FormField label="Expires in">
              <Select
                selectedKey={`${expiryDays}`}
                onSelectionChange={(k) => setExpiryDays(Number(k))}
              >
                {ACCESS_TOKEN_EXPIRY_DAYS.map((d) => (
                  <ListBoxItem
                    key={`${d}`}
                    label={`${d} days`}
                  />
                ))}
              </Select>
            </FormField>
          </Flex>
        </>
      )}
      {error && <CaptionP $color="text-danger">{error}</CaptionP>}
      <Button
        small
        css={{ alignSelf: 'flex-start' }}
        disabled={!!invalid}
        loading={saving}
        onClick={() =>
          link(
            mode === 'auth_json'
              ? {
                  kind: AgentCredentialKind.CodexChatgptAuth,
                  secret: authJson?.text ?? '',
                }
              : {
                  kind: AgentCredentialKind.CodexAccessToken,
                  secret: token,
                  expiresAt: dayjs().add(expiryDays, 'day').toISOString(),
                },
            () => {
              setAuthJson(null)
              setToken('')
              onLinked?.()
            }
          )
        }
      >
        Save
      </Button>
    </LinkFormFrame>
  )
}
