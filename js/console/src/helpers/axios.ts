import { Client, createClient } from '../generated/kubernetes/client'
import { fetchToken } from './auth'
import { kasAuthorization } from './temporaryCredentialStore'

const clients = new Map<string, Client>()

export const AxiosInstance = (clusterID: string) => {
  if (!clients.has(clusterID)) {
    const client = createClient()

    client.instance.interceptors.request.use((config) => {
      // a temporary credential the user opted into for this cluster wins over their own token while it lasts
      config.headers.Authorization = kasAuthorization(clusterID, fetchToken)
      return config
    })

    clients.set(clusterID, client)
  }

  return clients.get(clusterID)!
}
