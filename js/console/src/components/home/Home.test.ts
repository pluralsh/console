import { describe, expect, it } from 'vitest'

import { showsCloudSetup } from './Home'

describe('showsCloudSetup', () => {
  it('shows until the cloud connects', () => {
    expect(
      showsCloudSetup({
        isCloud: true,
        cloudConnected: false,
        webhookPending: false,
      })
    ).toBe(true)
  })

  it('keeps showing while the webhook step is unfinished, even once the cloud connects', () => {
    expect(
      showsCloudSetup({
        isCloud: true,
        cloudConnected: true,
        webhookPending: true,
      })
    ).toBe(true)
  })

  it("leaves the user's homepage alone once setup is done, or off Plural Cloud", () => {
    expect(
      showsCloudSetup({
        isCloud: true,
        cloudConnected: true,
        webhookPending: false,
      })
    ).toBe(false)
    expect(
      showsCloudSetup({
        isCloud: false,
        cloudConnected: false,
        webhookPending: true,
      })
    ).toBe(false)
  })
})
