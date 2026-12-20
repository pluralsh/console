import { Button, Callout, Flex } from '@pluralsh/design-system'
import { GqlError } from 'components/utils/Alert'
import { FullPageLoadingIndicator } from 'components/utils/LoadingIndicator'
import { Body2P } from 'components/utils/typography/Text'
import { useSudoCallbackMutation } from 'generated/graphql'
import { localized } from 'helpers/hostname'
import { setSudoToken } from 'helpers/sudo'
import {
  PendingSudoLogin,
  postSudoResult,
  removePendingSudoLogin,
  SUDO_REDIRECT_PATH,
} from 'helpers/sudoLogin'
import qs from 'query-string'
import { useEffect, useRef, useState } from 'react'
import { useLocation, useNavigate } from 'react-router-dom'

import { LoginPortal } from './LoginPortal'

// finishes a sudo login: exchanges the code for a sudo token and hands it to the page that asked for it, either the
// opener of this popup or, when popups were blocked, the page this tab returns to
export function SudoCallback({
  login,
  state,
}: {
  login: PendingSudoLogin
  state: string
}) {
  const location = useLocation()
  const navigate = useNavigate()
  const {
    code,
    error: oauthError,
    error_description: oauthErrorDescription,
  } = qs.parse(location.search)
  const [done, setDone] = useState(false)
  const started = useRef(false)
  const isPopup = login.mode === 'popup'

  const [mutation, { error, loading }] = useSudoCallbackMutation({
    onError: (error) => {
      if (isPopup) postSudoResult({ state, error: error.message })
    },
    onCompleted: ({ sudoCallback }) => {
      if (!sudoCallback) return
      removePendingSudoLogin(state)

      if (isPopup) {
        postSudoResult({
          state,
          token: sudoCallback.token,
          expiresAt: sudoCallback.expiresAt,
        })
        setDone(true)
        window.close()

        return
      }

      // this tab is the app, so the token can stay in memory across the client side navigation back
      setSudoToken(sudoCallback)
      navigate(login.returnTo || '/', { replace: true })
    },
  })

  useEffect(() => {
    if (started.current) return
    started.current = true

    if (typeof code !== 'string') {
      removePendingSudoLogin(state)
      if (isPopup)
        postSudoResult({
          state,
          error: `${oauthErrorDescription || oauthError || 'Your identity provider did not log you in'}`,
        })

      return
    }

    mutation({
      variables: { code, state, redirect: localized(SUDO_REDIRECT_PATH) },
    })
  }, [code, isPopup, mutation, oauthError, oauthErrorDescription, state])

  if (loading) return <FullPageLoadingIndicator />

  const failure =
    error ??
    (typeof code !== 'string'
      ? `${oauthErrorDescription || oauthError || 'Your identity provider did not log you in'}`
      : undefined)

  return (
    <LoginPortal>
      <Flex
        direction="column"
        gap="medium"
      >
        {failure ? (
          <GqlError
            header="Couldn't confirm it's you"
            error={failure}
          />
        ) : done ? (
          <Callout
            severity="success"
            title="You're confirmed"
          >
            You can close this window and go back to the console.
          </Callout>
        ) : null}
        {failure && (
          <Body2P $color="text-light">
            {isPopup
              ? 'Close this window and try again from the console.'
              : 'Go back and try the action again.'}
          </Body2P>
        )}
        {failure &&
          (isPopup ? (
            <Button onClick={() => window.close()}>Close window</Button>
          ) : (
            <Button onClick={() => navigate(login.returnTo || '/')}>
              Go back
            </Button>
          ))}
      </Flex>
    </LoginPortal>
  )
}
