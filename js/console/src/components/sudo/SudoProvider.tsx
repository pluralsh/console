import { useApolloClient } from '@apollo/client'
import {
  Button,
  Callout,
  Flex,
  LoadingSpinner,
  Modal,
} from '@pluralsh/design-system'
import { GqlError } from 'components/utils/Alert'
import { Body2P } from 'components/utils/typography/Text'
import {
  SudoLoginInfoQuery,
  SudoLoginInfoQueryVariables,
} from 'generated/graphql'
import { SudoLoginInfoDocument } from 'generated/graphql-documents'
import { localized } from 'helpers/hostname'
import {
  clearSudoToken,
  getSudoToken,
  isSudoRequiredError,
  setSudoToken,
} from 'helpers/sudo'
import {
  openSudoPopup,
  savePendingSudoLogin,
  stateFromOidcUri,
  SUDO_REDIRECT_PATH,
  SudoLoginError,
  waitForSudoResult,
} from 'helpers/sudoLogin'
import {
  createContext,
  ReactNode,
  use,
  useCallback,
  useEffect,
  useMemo,
  useRef,
  useState,
} from 'react'

export class SudoCancelledError extends SudoLoginError {
  constructor() {
    super('Sudo login cancelled')
  }
}

type SudoContextT = {
  // asks the user to log in again, resolving once a sudo token is in place
  requestSudo: () => Promise<void>
  // runs `fn`, and if the server wants sudo mode, logs in again and retries it once
  withSudo: <T>(fn: () => Promise<T>) => Promise<T>
}

const SudoContext = createContext<SudoContextT | null>(null)

export function useSudo(): SudoContextT {
  const ctx = use(SudoContext)
  if (!ctx) throw new Error('useSudo must be used within SudoProvider')

  return ctx
}

type Pending = {
  promise: Promise<void>
  resolve: () => void
  reject: (error: Error) => void
}

type Phase = 'confirm' | 'waiting'

function needsSudo(result: unknown) {
  return isSudoRequiredError((result as Nullable<{ errors?: unknown }>)?.errors)
}

// runs `fn` once, telling apart the server asking for sudo mode from its other outcomes
async function attemptSudo<T>(
  fn: () => Promise<T>
): Promise<{ sudo: true } | { sudo: false; result: T }> {
  let result: T
  try {
    result = await fn()
  } catch (error) {
    if (isSudoRequiredError(error)) return { sudo: true }
    throw error
  }

  return needsSudo(result) ? { sudo: true } : { sudo: false, result }
}

// runs `fn`, and if the server wants sudo mode, has the user log in again and retries it once
export async function runWithSudo<T>(
  fn: () => Promise<T>,
  requestSudo: () => Promise<void>
): Promise<T> {
  const first = await attemptSudo(fn)
  if (!first.sudo) return first.result

  clearSudoToken()
  await requestSudo()

  const second = await attemptSudo(fn)
  if (!second.sudo) return second.result

  clearSudoToken()
  throw new SudoLoginError(
    "The console didn't accept your new login, please try again"
  )
}

export function SudoProvider({ children }: { children: ReactNode }) {
  const pending = useRef<Pending | null>(null)
  const [open, setOpen] = useState(false)

  const requestSudo = useCallback(() => {
    if (getSudoToken()) return Promise.resolve()
    if (pending.current) return pending.current.promise

    let resolve!: () => void
    let reject!: (error: Error) => void
    const promise = new Promise<void>((res, rej) => {
      resolve = res
      reject = rej
    })

    pending.current = { promise, resolve, reject }
    setOpen(true)

    return promise
  }, [])

  const settle = useCallback((error?: Error) => {
    const current = pending.current

    pending.current = null
    setOpen(false)
    if (error) current?.reject(error)
    else current?.resolve()
  }, [])

  const withSudo = useCallback(
    <T,>(fn: () => Promise<T>) => runWithSudo(fn, requestSudo),
    [requestSudo]
  )

  const value = useMemo(
    () => ({ requestSudo, withSudo }),
    [requestSudo, withSudo]
  )

  return (
    <SudoContext value={value}>
      {children}
      {open && (
        <SudoModal
          onSuccess={() => settle()}
          onCancel={() => settle(new SudoCancelledError())}
        />
      )}
    </SudoContext>
  )
}

function SudoModal({
  onSuccess,
  onCancel,
}: {
  onSuccess: () => void
  onCancel: () => void
}) {
  const client = useApolloClient()
  const [phase, setPhase] = useState<Phase>('confirm')
  const [oidcUri, setOidcUri] = useState<string>()
  const [loadError, setLoadError] = useState<any>()
  const [loginError, setLoginError] = useState<string>()
  const abort = useRef<AbortController | null>(null)

  // a sudo login's state is single use, so every attempt needs a fresh login url. It's fetched before the user
  // clicks continue so the popup opens straight from the click, which keeps popup blockers happy
  const loadLoginUri = useCallback(() => {
    client
      .query<SudoLoginInfoQuery, SudoLoginInfoQueryVariables>({
        query: SudoLoginInfoDocument,
        variables: { redirect: localized(SUDO_REDIRECT_PATH) },
        fetchPolicy: 'no-cache',
      })
      .then(({ data }) => {
        const uri = data?.sudoLoginInfo?.oidcUri

        if (uri) setOidcUri(uri)
        else
          setLoadError(
            new Error(
              'Sudo mode is unavailable: this console has no OIDC login configured'
            )
          )
      })
      .catch(setLoadError)
  }, [client])

  useEffect(() => {
    loadLoginUri()

    return () => abort.current?.abort()
  }, [loadLoginUri])

  const start = () => {
    const state = oidcUri && stateFromOidcUri(oidcUri)

    if (!oidcUri || !state) {
      setLoginError('The login url has no state, cannot start a sudo login')

      return
    }

    setLoginError(undefined)
    savePendingSudoLogin(state, { mode: 'popup' })

    const popup = openSudoPopup(oidcUri)

    if (!popup) {
      // popups are blocked, log in again in this tab and come back here afterwards. Whatever was in progress on
      // this page is lost, so the action has to be redone once back
      const { pathname, search, hash } = window.location

      savePendingSudoLogin(state, {
        mode: 'redirect',
        returnTo: `${pathname}${search}${hash}`,
      })
      window.location.assign(oidcUri)

      return
    }

    const controller = new AbortController()

    abort.current = controller
    setPhase('waiting')
    waitForSudoResult(state, controller.signal)
      .then((token) => {
        setSudoToken(token)
        onSuccess()
      })
      .catch((error: Error) => {
        if (controller.signal.aborted) return
        setLoginError(error.message)
        setPhase('confirm')
        setOidcUri(undefined)
        setLoadError(undefined)
        loadLoginUri()
      })
  }

  const cancel = () => {
    abort.current?.abort()
    onCancel()
  }

  return (
    <Modal
      open
      onClose={cancel}
      header="Confirm it's you"
      actions={
        <Flex gap="medium">
          <Button
            secondary
            onClick={cancel}
          >
            Cancel
          </Button>
          {phase === 'confirm' && (
            <Button
              disabled={!oidcUri}
              loading={!oidcUri && !loadError}
              onClick={start}
            >
              Continue
            </Button>
          )}
        </Flex>
      }
    >
      <Flex
        direction="column"
        gap="medium"
      >
        <Body2P>
          This action needs a recent login. You'll be asked to log in again with
          your identity provider, in a popup window, to confirm it's you. Once
          you have, this action and other sensitive actions for the next few
          minutes go through without asking again.
        </Body2P>
        {phase === 'waiting' && (
          <Flex
            gap="small"
            align="center"
          >
            <LoadingSpinner />
            <Body2P $color="text-light">
              Waiting for you to finish logging in in the popup window. If you
              closed it, cancel and try again.
            </Body2P>
          </Flex>
        )}
        {loginError && (
          <Callout
            severity="danger"
            title="Couldn't confirm it's you"
          >
            {loginError}
          </Callout>
        )}
        {loadError && (
          <GqlError
            header="Cannot start a sudo login"
            error={loadError}
          />
        )}
      </Flex>
    </Modal>
  )
}
