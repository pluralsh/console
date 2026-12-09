import { type ComponentPropsWithoutRef, type ReactNode, useState } from 'react'
import styled from 'styled-components'

import CloseIcon from './icons/CloseIcon'
import IconFrame from './IconFrame'
import { ModalWrapper } from './ModalWrapper'

export type ImageLightboxProps = {
  open: boolean
  onClose: () => void
  src: Nullable<string>
  alt?: string
  /** shown under the image, eg the file name */
  caption?: ReactNode
  /** extra controls beside the close button, eg a link to the file */
  actions?: ReactNode
}

/**
 * Shows an image at full size over the page. Closes on escape, a click on the backdrop, or the close button.
 */
export function ImageLightbox({
  open,
  onClose,
  src,
  alt = '',
  caption,
  actions,
}: ImageLightboxProps) {
  return (
    <ModalWrapper
      open={open}
      onOpenChange={(next) => !next && onClose()}
      title={alt || 'Image'}
      css={{
        background: 'transparent',
        boxShadow: 'none',
        overflow: 'visible',
      }}
    >
      <LightboxSC>
        <div className="controls">
          {actions}
          <IconFrame
            clickable
            type="floating"
            size="medium"
            tooltip="Close"
            icon={<CloseIcon />}
            onClick={onClose}
          />
        </div>
        {src && (
          <img
            className="image"
            src={src}
            alt={alt}
          />
        )}
        {caption && <div className="caption">{caption}</div>}
      </LightboxSC>
    </ModalWrapper>
  )
}

/**
 * An image that opens in an `ImageLightbox` when clicked.
 */
export function ExpandableImage({
  src,
  alt = '',
  caption,
  actions,
  ...props
}: Omit<ComponentPropsWithoutRef<'img'>, 'src'> &
  Pick<ImageLightboxProps, 'caption' | 'actions'> & {
    src: Nullable<string>
  }) {
  const [open, setOpen] = useState(false)
  return (
    <>
      <ExpandButtonSC
        type="button"
        aria-label={alt ? `Expand ${alt}` : 'Expand image'}
        onClick={(e) => {
          e.stopPropagation()
          setOpen(true)
        }}
      >
        <img
          src={src ?? undefined}
          alt={alt}
          {...props}
        />
      </ExpandButtonSC>
      <ImageLightbox
        open={open}
        onClose={() => setOpen(false)}
        src={src}
        alt={alt}
        caption={caption}
        actions={actions}
      />
    </>
  )
}

const LightboxSC = styled.div(({ theme }) => ({
  display: 'flex',
  flexDirection: 'column',
  alignItems: 'center',
  gap: theme.spacing.small,
  maxWidth: 'calc(100vw - 96px)',
  maxHeight: 'calc(100vh - 96px)',
  '.controls': {
    alignSelf: 'flex-end',
    display: 'flex',
    alignItems: 'center',
    gap: theme.spacing.xsmall,
  },
  '.image': {
    display: 'block',
    maxWidth: '100%',
    // leaves room for the controls and caption
    maxHeight: 'calc(100vh - 200px)',
    objectFit: 'contain',
    borderRadius: theme.borderRadiuses.medium,
    background: theme.colors['fill-zero'],
    boxShadow: theme.boxShadows.modal,
  },
  '.caption': {
    ...theme.partials.text.caption,
    color: theme.colors['text-light'],
    textAlign: 'center',
    wordBreak: 'break-word',
  },
}))

const ExpandButtonSC = styled.button(({ theme }) => ({
  appearance: 'none',
  background: 'none',
  border: 'none',
  padding: 0,
  margin: 0,
  font: 'inherit',
  color: 'inherit',
  display: 'inline-flex',
  maxWidth: '100%',
  cursor: 'zoom-in',
  borderRadius: theme.borderRadiuses.medium,
  '&:focus-visible': { outline: theme.borders['outline-focused'] },
}))
