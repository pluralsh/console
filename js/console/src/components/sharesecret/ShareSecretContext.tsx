import { ReactElement, createContext, useContext, useState } from 'react'

import { ModalMountTransition } from '../utils/ModalMountTransition'

import ShareSecretModal from './ShareSecretModal'

interface ContextProps {
  open: () => void
}

const ShareSecretContext = createContext<ContextProps>({} as ContextProps)

export function ShareSecretProvider({ children }): ReactElement<any> {
  const [open, setOpen] = useState<boolean>(false)
  const doOpen = () => setOpen(true)
  const context = {
    open: doOpen,
  } as ContextProps

  return (
    <ShareSecretContext value={context}>
      {children}
      <ModalMountTransition open={open}>
        <ShareSecretModal
          open={open}
          setOpen={setOpen}
        />
      </ModalMountTransition>
    </ShareSecretContext>
  )
}

export const useShareSecretContext = () => {
  const ctx = useContext(ShareSecretContext)

  if (!ctx) {
    throw Error(
      'useShareSecretContext() must be used within a ShareSecretContext'
    )
  }

  return ctx
}

export const useShareSecretOpen = () => {
  const { open } = useShareSecretContext()

  return open
}
