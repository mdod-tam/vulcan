import Auth, { registerWebAuthn, verifyWebAuthn } from '../../app/javascript/auth'
import * as WebAuthnJSON from '@github/webauthn-json'

jest.mock('@github/webauthn-json', () => ({ get: jest.fn(), create: jest.fn() }))

beforeEach(() => {
  jest.useFakeTimers()
  global.fetch = jest.fn()
  WebAuthnJSON.create.mockReset()
  WebAuthnJSON.get.mockReset()
})
afterEach(() => {
  document.querySelector('meta[name="csrf-token"]')?.remove()
  jest.useRealTimers()
  jest.restoreAllMocks()
})

test('requests use the current page token after Turbo replaces the session token', async () => {
  const token = document.createElement('meta')
  token.name = 'csrf-token'
  token.content = 'before-signup'
  document.head.appendChild(token)
  fetch.mockResolvedValue({ ok: true, status: 200, json: async () => ({}) })

  await Auth.sendRequest('/options', 'POST', {})
  token.content = 'after-signup'
  await Auth.sendRequest('/credentials/webauthn', 'POST', {})

  expect(fetch.mock.calls.map(([, request]) => request.headers['X-CSRF-Token']))
    .toEqual(['before-signup', 'after-signup'])
})

test('registration reads the page token after the authenticator finishes', async () => {
  const token = document.createElement('meta')
  token.name = 'csrf-token'
  token.content = 'before-authenticator'
  document.head.appendChild(token)
  WebAuthnJSON.create.mockImplementation(async () => {
    token.content = 'current-token'
    return { id: 'key' }
  })
  fetch.mockResolvedValue({ ok: true, status: 200, json: async () => ({}) })

  await registerWebAuthn('/credentials/webauthn', { challenge: 'challenge' }, 'Laptop', null)

  expect(fetch.mock.calls[0][1].headers['X-CSRF-Token']).toBe('current-token')
})

test('registration retains callback path nickname and feedback callback', async () => {
  const credential = { id: 'key', response: { attestationObject: 'attestation' } }
  WebAuthnJSON.create.mockResolvedValue(credential)
  fetch.mockResolvedValue({ ok: true, status: 200, json: async () => ({ registered: true }) })
  const feedback = jest.fn()
  const options = { challenge: 'challenge' }
  const result = await registerWebAuthn('/credentials/webauthn?credential_nickname=Office', options, 'Office', feedback)
  expect(WebAuthnJSON.create).toHaveBeenCalledWith({ publicKey: options })
  expect(fetch).toHaveBeenCalledWith('/credentials/webauthn', expect.objectContaining({
    method: 'POST', credentials: 'same-origin', body: JSON.stringify({ ...credential, credential_nickname: 'Office' })
  }))
  expect(result).toEqual({ success: true, data: { registered: true } })
  expect(feedback).toHaveBeenCalledWith('Preparing to register security key...', false)
})

test('verification retains the fallback WebAuthn endpoint', async () => {
  WebAuthnJSON.get.mockResolvedValue({ id: 'key' })
  fetch.mockResolvedValue({ ok: true, status: 200, json: async () => ({ verified: true }) })
  await verifyWebAuthn({ challenge: 'challenge' }, null, jest.fn())
  expect(fetch.mock.calls[0][0]).toBe('/two_factor_authentication/verify/webauthn')
  expect(JSON.parse(fetch.mock.calls[0][1].body)).toEqual({ two_factor_authentication: { id: 'key' } })
})

test('the 15 second timeout aborts the request and retains localized timeout feedback', async () => {
  fetch.mockImplementation((url, options) => new Promise((resolve, reject) => {
    options.signal.addEventListener('abort', () => reject(new DOMException('timeout', 'AbortError')))
  }))
  const pending = Auth.sendRequest('/verify', 'POST', {}, { timedOut: 'Tiempo agotado' })
  await jest.advanceTimersByTimeAsync(14999)
  expect(fetch.mock.calls[0][1].signal.aborted).toBe(false)
  await jest.advanceTimersByTimeAsync(1)
  await expect(pending).resolves.toMatchObject({ success: false, message: 'Tiempo agotado' })
  expect(fetch.mock.calls[0][1].signal.aborted).toBe(true)
})

test('502 and 503 use the existing bounded backoff before a successful response', async () => {
  fetch.mockResolvedValueOnce({ status: 502 }).mockResolvedValueOnce({ status: 503 })
    .mockResolvedValue({ status: 200, ok: true, json: async () => ({ verified: true }) })
  const pending = Auth.sendRequest('/verify', 'POST')
  await jest.advanceTimersByTimeAsync(499)
  expect(fetch).toHaveBeenCalledTimes(1)
  await jest.advanceTimersByTimeAsync(1)
  expect(fetch).toHaveBeenCalledTimes(2)
  await jest.advanceTimersByTimeAsync(1000)
  await expect(pending).resolves.toMatchObject({ success: true })
  expect(fetch).toHaveBeenCalledTimes(3)
  expect(jest.getTimerCount()).toBe(0)
})

test('network failures log only the error category without the request URL or message', async () => {
  const log = jest.spyOn(console, 'error').mockImplementation(() => {})
  fetch.mockRejectedValue(new TypeError('private-network@example.test'))

  const result = await Auth.sendRequest('/verify?token=private-request-secret', 'POST', {}, { networkError: 'Try again' })

  expect(result).toEqual({ success: false, message: 'Try again', details: '' })
  expect(log).toHaveBeenCalledWith('Network request failed:', 'TypeError')
  expect(JSON.stringify(log.mock.calls)).not.toMatch(/private-network|private-request/)
})

test.each(['registerWebAuthnCredential', 'verifyWebAuthnCredential'])('%s retains safe feedback and drops browser exception details', async (operation) => {
  const log = jest.spyOn(console, 'error').mockImplementation(() => {})
  const failure = new DOMException('private-device@example.test token=private-device-secret', 'NotAllowedError')
  WebAuthnJSON.create.mockRejectedValue(failure)
  WebAuthnJSON.get.mockRejectedValue(failure)
  const feedback = jest.fn()

  const result = operation === 'registerWebAuthnCredential'
    ? await Auth[operation]('/register', {}, 'Office', feedback)
    : await Auth[operation]({}, '/verify', feedback)

  expect(result).toEqual({ success: false, message: 'The operation was cancelled or timed out.', details: '' })
  expect(feedback).toHaveBeenLastCalledWith(result.message, true)
  expect(log).toHaveBeenCalledWith(expect.stringContaining('failed:'), 'NotAllowedError')
  expect(JSON.stringify([result, log.mock.calls])).not.toMatch(/private-device/)
})

test('HTTP failures preserve mapped feedback without copying or logging server diagnostics', async () => {
  const log = jest.spyOn(console, 'error').mockImplementation(() => {})
  const result = await Auth.handleResponse({
    ok: false, status: 422,
    json: async () => ({ error_code: 'verification_failed', error: 'private-server@example.test', details: 'token=private-server-secret' })
  }, { verification_failed: 'Try the security key again' })

  expect(result).toEqual({ success: false, message: 'Try the security key again', details: '' })
  expect(log).toHaveBeenCalledWith('Operation failed with status 422')
  expect(JSON.stringify([result, log.mock.calls])).not.toMatch(/private-server/)
})

test('only the enrollment reauthentication response asks for a new identity check', async () => {
  const messages = { failed: 'Try again.', reauthenticate: 'Confirm again.' }
  const response = (status, url) => ({ ok: false, status, json: async () => ({ redirect_url: url, error: 'private' }) })
  const path = '/reauthentication/new?return_to=setup'
  expect(await Auth.handleResponse(response(403, path), messages))
    .toMatchObject({ success: false, reauthenticationRequired: true, message: 'Confirm again.' })
  for (const reply of [response(403, '/other'), response(403, 'https://example.org' + path), response(422, path)]) {
    expect(await Auth.handleResponse(reply, messages)).toEqual({ success: false, message: 'Try again.', details: '' })
  }
  expect(await Auth.handleResponse(response(403, path), { failed: 'Try again.' }))
    .toEqual({ success: false, message: 'Try again.', details: '' })
})
