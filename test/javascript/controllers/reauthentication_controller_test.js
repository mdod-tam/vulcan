import { Application } from "@hotwired/stimulus"
import { waitFor } from "@testing-library/dom"
import * as WebAuthnJSON from "@github/webauthn-json"
import ReauthenticationController from "controllers/auth/reauthentication_controller"

jest.mock("@github/webauthn-json", () => ({ get: jest.fn() }))

let application, controller, form
const originalFetch = global.fetch

beforeEach(async () => {
  document.head.innerHTML = '<meta name="csrf-token" content="current-csrf">'
  document.body.innerHTML = `<form data-controller="reauthentication" data-reauthentication-options-url-value="/reauthentication/webauthn_options"
    data-reauthentication-sms-url-value="/reauthentication/sms_code" data-reauthentication-error-value="Please try again">
    <input name="password" value="secret-password" data-reauthentication-target="password" required>
    <input name="factor_type" data-reauthentication-target="method" type="hidden">
    <button type="button" data-reauthentication-target="methodButton" data-verification-method="totp">Use app</button>
    <button type="button" data-reauthentication-target="methodButton" data-verification-method="webauthn">Use key</button>
    <button type="button" data-reauthentication-target="methodButton" data-verification-method="sms">Use SMS</button>
    <fieldset hidden disabled data-reauthentication-target="codePanel" data-verification-method="totp">
      <input name="code" data-reauthentication-target="code" required>
    </fieldset>
    <fieldset hidden disabled data-reauthentication-target="codePanel" data-verification-method="sms">
      <select name="credential_id"><option value="7">•••• 1234</option></select>
      <button type="button">Send</button>
      <input name="code" data-reauthentication-target="code" required>
    </fieldset>
    <input name="credential" data-reauthentication-target="credential" type="hidden">
    <p data-reauthentication-target="feedback" tabindex="-1" role="status"></p>
  </form>`
  application = Application.start()
  application.register("reauthentication", ReauthenticationController)
  await waitFor(() => expect(application.controllers).toHaveLength(1))
  form = document.querySelector("form")
  controller = application.controllers[0]
  global.fetch = jest.fn()
  WebAuthnJSON.get.mockReset()
})

afterEach(() => {
  application.stop()
  document.body.innerHTML = ""
  document.head.innerHTML = ""
  global.fetch = originalFetch
  jest.restoreAllMocks()
})

function useMethod(method) {
  return controller.useMethod({ currentTarget: form.querySelector(`button[data-verification-method="${method}"]`) })
}

test("changing method enables only the selected code fields and discards previous assertions", async () => {
  await useMethod("totp")
  const [appCode, smsCode] = controller.codeTargets
  appCode.value = "123456"
  controller.credentialTarget.value = '{"id":"old-key"}'
  await useMethod("sms")
  expect(appCode).toBeDisabled()
  expect(smsCode).toBeEnabled()
  expect(new FormData(form).getAll("code")).toEqual([""])
  expect(new FormData(form).get("factor_type")).toBe("sms")
  expect(controller.credentialTarget.value).toBe("")
})

test("a refused key challenge restores the method buttons and focuses safe retry guidance", async () => {
  fetch.mockResolvedValue({ ok: false, status: 403 })
  await useMethod("webauthn")
  controller.methodButtonTargets.forEach(button => expect(button).toBeEnabled())
  expect(controller.feedbackTarget).toHaveFocus()
  expect(controller.feedbackTarget).toHaveTextContent("Please try again")
  expect(WebAuthnJSON.get).not.toHaveBeenCalled()
  expect(controller.credentialTarget.value).toBe("")
})

test("key verification uses the requested challenge then returns to native form submission", async () => {
  fetch.mockResolvedValue({ ok: true, json: async () => ({ challenge: "new-challenge" }) })
  WebAuthnJSON.get.mockResolvedValue({ id: "verified-key" })
  const requestSubmit = jest.spyOn(form, "requestSubmit").mockImplementation(() => {})
  await useMethod("webauthn")
  expect(WebAuthnJSON.get).toHaveBeenCalledWith({ publicKey: { challenge: "new-challenge" } })
  expect(controller.credentialTarget.value).toBe('{"id":"verified-key"}')
  expect(requestSubmit).toHaveBeenCalledTimes(1)
  expect(fetch).toHaveBeenCalledWith("/reauthentication/webauthn_options", expect.objectContaining({
    method: "POST", headers: expect.objectContaining({ "X-CSRF-Token": "current-csrf" })
  }))
  expect(new FormData(form).has("code")).toBe(false)
})

test("failed SMS delivery restores the button and does not advance verification", async () => {
  await useMethod("sms")
  fetch.mockRejectedValue(new Error("private-provider-detail"))
  const button = form.querySelector('fieldset[data-verification-method="sms"] button')
  await controller.sendSms({ currentTarget: button })
  expect(button).toBeEnabled()
  expect(controller.feedbackTarget).toHaveTextContent("Please try again")
  expect(controller.feedbackTarget).not.toHaveTextContent("private-provider-detail")
})
