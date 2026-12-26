import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["waitlistMessage"]

  async submitWaitlist(event) {
    event.preventDefault()

    const form = event.target
    const emailInput = form.querySelector('input[name="email"]')
    const submitButton = form.querySelector('button[type="submit"]')
    const email = emailInput.value.trim()

    if (!email) return

    // Store original button text before changing
    const originalText = submitButton.textContent

    // Disable form during submission
    submitButton.disabled = true
    submitButton.textContent = submitButton.dataset.submitting || 'Sending...'

    try {
      const locale = document.documentElement.lang || 'en'
      const csrfToken = document.querySelector('meta[name="csrf-token"]')?.content

      if (!csrfToken) {
        throw new Error('CSRF token not found')
      }

      // English is the default locale with no prefix (routes redirect /en/* to /*)
      const url = locale === 'en' ? '/waitlist' : `/${locale}/waitlist`
      const response = await fetch(url, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'X-CSRF-Token': csrfToken
        },
        body: JSON.stringify({
          waitlist_signup: { email }
        })
      })

      const data = await response.json()

      if (data.success) {
        this.showMessage(data.message, 'success')
        form.reset()
      } else {
        this.showMessage(data.errors?.join(', ') || 'Something went wrong', 'error')
      }
    } catch (error) {
      console.error('Waitlist submission error:', error)
      this.showMessage('Network error. Please try again.', 'error')
    } finally {
      submitButton.disabled = false
      submitButton.textContent = originalText
    }
  }

  showMessage(message, type) {
    if (!this.hasWaitlistMessageTarget) return

    const messageEl = this.waitlistMessageTarget
    messageEl.innerHTML = message
    messageEl.className = `waitlist-message waitlist-message-${type}`
    messageEl.style.display = 'block'

    // Hide after 10 seconds if it contains a link, otherwise 5 seconds
    const timeout = message.includes('<a') ? 10000 : 5000
    setTimeout(() => {
      messageEl.style.display = 'none'
    }, timeout)
  }
}
