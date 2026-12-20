// the approval landing page of a temporary credential request, deliberately not linked from navigation: approvers
// reach it through the link its requester shares
export const TEMPORARY_CREDENTIAL_REQUEST_REL_PATH =
  'temporary-credentials' as const
export const TEMPORARY_CREDENTIAL_REQUEST_PARAM_ID = 'externalId' as const

export const getTemporaryCredentialRequestAbsPath = (externalId: string) =>
  `/${TEMPORARY_CREDENTIAL_REQUEST_REL_PATH}/${encodeURIComponent(externalId)}`

export const getTemporaryCredentialApprovalLink = (externalId: string) =>
  `${window.location.origin}${getTemporaryCredentialRequestAbsPath(externalId)}`
