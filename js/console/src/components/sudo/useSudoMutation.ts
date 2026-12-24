import {
  ApolloError,
  FetchResult,
  MutationFunctionOptions,
  MutationHookOptions,
  OperationVariables,
  TypedDocumentNode,
  useMutation,
} from '@apollo/client'
import { isSudoRequiredError } from 'helpers/sudo'
import { SudoLoginError } from 'helpers/sudoLogin'
import { useCallback, useState } from 'react'

import { SudoCancelledError, useSudo } from './SudoProvider'

// useMutation for a sudo-gated mutation (see SUDO_OPERATIONS in helpers/sudo): when the server asks for sudo mode
// it walks the user through logging in again and retries once. The returned function never rejects; failures land
// in `error`, and a cancelled login just resolves undefined
export function useSudoMutation<
  TData,
  TVariables extends OperationVariables = OperationVariables,
>(
  document: TypedDocumentNode<TData, TVariables>,
  options?: MutationHookOptions<TData, TVariables>
) {
  const { withSudo } = useSudo()
  const [mutate, result] = useMutation(document, options)
  const [sudoError, setSudoError] = useState<Error>()

  const run = useCallback(
    async (
      opts?: MutationFunctionOptions<TData, TVariables>
    ): Promise<FetchResult<TData> | undefined> => {
      setSudoError(undefined)
      try {
        return await withSudo(() => mutate(opts))
      } catch (error) {
        if (error instanceof SudoCancelledError) return undefined
        if (error instanceof SudoLoginError) setSudoError(error)
        // anything else is an ApolloError already in `result.error`
        return undefined
      }
    },
    [mutate, withSudo]
  )

  // the first, sudo-less attempt's error is expected and handled, don't show it
  const apolloError: ApolloError | undefined =
    result.error && !isSudoRequiredError(result.error)
      ? result.error
      : undefined

  return [run, { ...result, error: sudoError ?? apolloError }] as const
}
