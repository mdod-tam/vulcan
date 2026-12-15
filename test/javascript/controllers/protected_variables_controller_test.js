import { Application } from "@hotwired/stimulus"
import ProtectedVariablesController from "../../../app/javascript/controllers/admin/protected_variables_controller"

describe("ProtectedVariablesController", () => {
  let application

  beforeEach(async () => {
    document.body.innerHTML = `
      <div data-controller="protected-variables">
        <input data-protected-variables-target="subjectInput" value="Subject {{ name }}">
        <div data-protected-variables-target="subjectEditor" contenteditable="true" hidden></div>
        <select data-protected-variables-target="subjectVariableSelect">
          <option value="">-- Select a variable to insert --</option>
          <option value="{{ name }}"
                  data-variable-name="name"
                  data-variable-kind="required">Name</option>
          <option value="{{ nickname }}"
                  data-variable-name="nickname"
                  data-variable-kind="optional">Nickname</option>
        </select>
        <textarea data-protected-variables-target="textarea">Hello {{- user.first_name -}} and {{ name }}</textarea>
        <div data-protected-variables-target="editor"></div>
        <select data-protected-variables-target="variableSelect">
          <option value="">-- Select a variable to insert --</option>
          <option value="{{ name }}"
                  data-variable-name="name"
                  data-variable-kind="required">Name</option>
          <option value="{{ nickname }}"
                  data-variable-name="nickname"
                  data-variable-kind="optional">Nickname</option>
          <option value="{{ user.first_name }}" data-variable-name="user.first_name">First name</option>
        </select>
      </div>
    `

    application = Application.start()
    application.register("protected-variables", ProtectedVariablesController)
    await Promise.resolve()
  })

  afterEach(() => {
    application.stop()
    jest.restoreAllMocks()
    document.body.innerHTML = ""
  })

  test("reconnection owns each listener once and disconnect removes it", () => {
    const element = document.querySelector('[data-controller="protected-variables"]')
    const controller = application.getControllerForElementAndIdentifier(element, 'protected-variables')
    const sync = jest.spyOn(controller, 'syncField')
    controller.disconnect()
    controller.connect()
    element.dispatchEvent(new Event('submit'))
    expect(sync).toHaveBeenCalledTimes(2)
    controller.disconnect()
    element.dispatchEvent(new Event('submit'))
    expect(sync).toHaveBeenCalledTimes(2)
  })

  test("protects Liquid trim output tags", () => {
    const variables = Array.from(document.querySelectorAll(".protected-variable")).map((node) => node.textContent)

    expect(variables).toContain("First name")
    expect(variables).toContain("Name")
    expect(document.querySelector('[data-placeholder="{{- user.first_name -}}"]').textContent).toBe("First name")
  })

  test("optional variables remain selectable and use Liquid placeholders", () => {
    const optionalVariableOption = document.querySelector("[data-protected-variables-target='variableSelect'] option[data-variable-kind='optional']")
    const variableSelect = document.querySelector("[data-protected-variables-target='variableSelect']")
    const textarea = document.querySelector("[data-protected-variables-target='textarea']")

    expect(optionalVariableOption.value).toBe("{{ nickname }}")
    expect(optionalVariableOption.disabled).toBe(false)
    variableSelect.value = optionalVariableOption.value
    variableSelect.dispatchEvent(new Event("change"))
    expect(textarea.value).toContain("{{ nickname }}")
  })

  test("inserts selected variable into subject at cursor", () => {
    const subjectInput = document.querySelector("[data-protected-variables-target='subjectInput']")
    const subjectSelect = document.querySelector("[data-protected-variables-target='subjectVariableSelect']")
    const editor = document.querySelector("[data-protected-variables-target='subjectEditor']")
    editor.textContent = "Hello friend"
    const range = document.createRange()
    range.setStart(editor.firstChild, 6)
    range.collapse(true)
    window.getSelection().removeAllRanges()
    window.getSelection().addRange(range)

    subjectSelect.value = "{{ name }}"
    subjectSelect.dispatchEvent(new Event("change"))

    expect(subjectInput.value).toBe("Hello {{ name }}friend")
    expect(editor.querySelector(".protected-variable").textContent).toBe("Name")
    expect(editor.textContent).toBe("Hello Namefriend")
    expect(subjectSelect.value).toBe("")
  })

  test("inserts selected variable into body at saved cursor", () => {
    const editor = document.querySelector("[data-protected-variables-target='editor']")
    const textarea = document.querySelector("[data-protected-variables-target='textarea']")
    const variableSelect = document.querySelector("[data-protected-variables-target='variableSelect']")
    editor.textContent = "Hello friend"
    textarea.value = "Hello friend"

    const range = document.createRange()
    range.setStart(editor.firstChild, 6)
    range.collapse(true)
    window.getSelection().removeAllRanges()
    window.getSelection().addRange(range)

    variableSelect.value = "{{ name }}"
    variableSelect.dispatchEvent(new Event("change"))

    expect(textarea.value).toBe("Hello {{ name }}friend")
    expect(variableSelect.value).toBe("")
  })

  test("restores the last body cursor when select interaction clears selection", () => {
    const editor = document.querySelector("[data-protected-variables-target='editor']")
    const textarea = document.querySelector("[data-protected-variables-target='textarea']")
    const variableSelect = document.querySelector("[data-protected-variables-target='variableSelect']")
    editor.textContent = "Hello friend"
    textarea.value = "Hello friend"

    const range = document.createRange()
    range.setStart(editor.firstChild, 6)
    range.collapse(true)
    window.getSelection().removeAllRanges()
    window.getSelection().addRange(range)
    editor.dispatchEvent(new Event("keyup"))
    window.getSelection().removeAllRanges()

    variableSelect.value = "{{ name }}"
    variableSelect.dispatchEvent(new Event("change"))

    expect(textarea.value).toBe("Hello {{ name }}friend")
  })

  test("appends selected body variable when no cursor was saved", () => {
    const editor = document.querySelector("[data-protected-variables-target='editor']")
    const textarea = document.querySelector("[data-protected-variables-target='textarea']")
    const variableSelect = document.querySelector("[data-protected-variables-target='variableSelect']")
    editor.textContent = "Hello"
    textarea.value = "Hello"
    window.getSelection().removeAllRanges()

    variableSelect.value = "{{ name }}"
    variableSelect.dispatchEvent(new Event("change"))

    expect(textarea.value).toBe("Hello{{ name }}")
  })

  test("pastes plain text and syncs it without HTML formatting", () => {
    const editor = document.querySelector("[data-protected-variables-target='editor']")
    const textarea = document.querySelector("[data-protected-variables-target='textarea']")
    const event = new Event("paste", { bubbles: true, cancelable: true })
    Object.defineProperty(event, "clipboardData", {
      value: {
        getData: (type) => (type === "text/plain" ? "Pasted\nText" : "<strong>Pasted</strong>")
      }
    })

    editor.innerHTML = ""
    window.getSelection().removeAllRanges()
    editor.dispatchEvent(event)

    expect(event.defaultPrevented).toBe(true)
    expect(textarea.value).toBe("Pasted\nText")
    expect(editor.innerHTML).toBe("Pasted\nText")
  })

  test("copies and pastes a detail without changing what the template submits", () => {
    const body = document.querySelector("[data-protected-variables-target='editor']")
    const subject = document.querySelector("[data-protected-variables-target='subjectEditor']")
    const subjectInput = document.querySelector("[data-protected-variables-target='subjectInput']")
    const range = document.createRange()
    range.selectNode(body.querySelector('[data-placeholder="{{ name }}"]'))
    window.getSelection().removeAllRanges()
    window.getSelection().addRange(range)
    const clipboard = new Map()
    const copy = new Event("copy", { cancelable: true })
    Object.defineProperty(copy, "clipboardData", { value: { setData: (type, value) => clipboard.set(type, value) } })
    body.dispatchEvent(copy)

    const paste = new Event("paste", { cancelable: true })
    Object.defineProperty(paste, "clipboardData", { value: { getData: type => clipboard.get(type) } })
    subject.textContent = "Hello "
    window.getSelection().removeAllRanges()
    subject.dispatchEvent(paste)

    expect(copy.defaultPrevented).toBe(true)
    expect(subject.textContent).toBe("Hello Name")
    expect(subjectInput.value).toBe("Hello {{ name }}")
  })

  test("preserves pasted block formatting when syncing to textarea", () => {
    const editor = document.querySelector("[data-protected-variables-target='editor']")
    const textarea = document.querySelector("[data-protected-variables-target='textarea']")

    editor.innerHTML = '<div>First paragraph</div><p>Second <span class="protected-variable" contenteditable="false" data-placeholder="{{ name }}">Name</span><br>third line</p><div><span>Fourth line</span></div>'

    editor.dispatchEvent(new Event("input"))

    expect(textarea.value).toBe("First paragraph\nSecond {{ name }}\nthird line\nFourth line")
  })
})
