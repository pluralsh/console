import { Home } from 'components/home/Home'
import { EmailSettings } from 'components/profile/EmailSettings'
import MyProfile from 'components/profile/MyProfile'
import { Groups } from 'components/profile/Groups'
import { Profile } from 'components/profile/Profile'
import { Security } from 'components/profile/Security'
import { Navigate, Route, RouteObject, Routes } from 'react-router-dom'

import { GitHubSetup } from 'components/cloud-setup/GitHubSetup.tsx'
import { TemporaryCredentialRequestPage } from 'components/temporary-credentials/TemporaryCredentialRequestPage'
import { ProfileTemporaryCredentials } from 'components/temporary-credentials/ConsoleTemporaryCredentials'
import {
  PROFILE_TEMPORARY_CREDENTIALS_REL_PATH,
  TEMPORARY_CREDENTIAL_REQUEST_PARAM_ID,
  TEMPORARY_CREDENTIAL_REQUEST_REL_PATH,
} from './temporaryCredentialsRoutesConsts'
import { aiRoutes } from './aiRoutes.tsx'
import { alertRoutes } from './alertRoutes'
import { cdRoutes } from './cdRoutes'
import { costManagementRoutes } from './costManagementRoutes.tsx'
import { edgeRoutes } from './edgeRoutes.tsx'
import { flowRoutes } from './flowRoutes.tsx'
import { kubernetesRoutes } from './kubernetesRoute'
import { secretsRoutes } from './secretsRoute'
import { securityRoutes } from './securityRoutes'
import { selfServiceRoutes } from './selfServiceRoutes'
import { settingsRoutes } from './settingsRoutes'
import { stacksRoutes } from './stacksRoutes'
import { workbenchesRoutes } from './workbenchesRoutes'
import { AccessTokens } from 'components/profile/access-tokens/AccessTokens.tsx'
import { AiSubscriptions } from 'components/profile/ai-subscriptions/AiSubscriptions'
import { AI_SUBSCRIPTIONS_REL_PATH } from 'components/workbenches/workbench/devboxes/devboxCredentials'

const profileRoutes = [
  <Route
    path="profile"
    element={<MyProfile />}
  >
    <Route
      index
      element={
        <Navigate
          replace
          to="me"
        />
      }
    />
    <Route
      path="me"
      element={<Profile />}
    />
    <Route
      path="email-settings"
      element={<EmailSettings />}
    />
    <Route
      path="security"
      element={<Security />}
    />
    <Route
      path="groups"
      element={<Groups />}
    />
    <Route
      path="access-tokens"
      element={<AccessTokens />}
    />
    <Route
      path={AI_SUBSCRIPTIONS_REL_PATH}
      element={<AiSubscriptions />}
    />
    <Route
      path={PROFILE_TEMPORARY_CREDENTIALS_REL_PATH}
      element={<ProfileTemporaryCredentials />}
    />
  </Route>,
]

export const consoleComponentRoutes = [
  ...edgeRoutes,
  ...stacksRoutes,
  // ...incidentsRoutes,
  ...securityRoutes,
  // ...backupsRoutes,
  ...costManagementRoutes,
  ...profileRoutes,
  ...cdRoutes,
  settingsRoutes,
  kubernetesRoutes,
  ...aiRoutes,
  ...flowRoutes,
  ...selfServiceRoutes,
  ...workbenchesRoutes,
  ...alertRoutes,
].map((route, idx) => ({ ...route, key: route.props.path ?? idx }))

export const consoleRoutes: RouteObject[] = [
  {
    path: '*',
    element: <Routes>{consoleComponentRoutes}</Routes>,
  },
  {
    index: true,
    element: <Home />,
  },
  {
    path: 'home',
    element: <Home />,
  },
  {
    path: 'github/setup',
    element: <GitHubSetup />,
  },
  {
    path: `${TEMPORARY_CREDENTIAL_REQUEST_REL_PATH}/:${TEMPORARY_CREDENTIAL_REQUEST_PARAM_ID}`,
    element: <TemporaryCredentialRequestPage />,
  },
  ...secretsRoutes,
]
