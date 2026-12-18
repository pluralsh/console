import { AlertDetails } from 'components/alerts/AlertDetails'
import { Route } from 'react-router-dom'
import { ALERT_ABS_PATH } from './alertRoutesConsts'

export const alertRoutes = [
  <Route
    path={ALERT_ABS_PATH}
    element={<AlertDetails />}
  />,
]
