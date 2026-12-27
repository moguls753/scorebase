# frozen_string_literal: true

module RequestTraffic
  # Sec-Purpose may include ;prerender. Turbo and Firefox use their own headers.
  def self.prefetch?(env)
    env["HTTP_SEC_PURPOSE"].to_s.partition(";").first == "prefetch" ||
      env["HTTP_X_MOZ"] == "prefetch" ||
      env["HTTP_X_SEC_PURPOSE"] == "prefetch" ||
      env["HTTP_PURPOSE"] == "prefetch"
  end

  # Explicit client product/version tokens, not device names or headless rendering.
  def self.explicit_automation?(agent)
    agent.to_s.b.match?(%r{
      (?:\A|[\s;(])
      (?:playwright|puppeteer|selenium|curl|wget|python-requests|go-http-client|claude-user|perplexity-user|meta-externalagent)/\d
    }ix)
  end

  # A bounded hint for metrics, not a substitute for DeviceDetector in view counting.
  def self.metric_label(env)
    return "prefetch" if prefetch?(env)

    agent = env["HTTP_USER_AGENT"]
    return "likely_bot" if agent.nil? || agent.bytesize < 20
    return "likely_bot" if agent.byteslice(0, 256).b.match?(/bot\b|crawler|spider|slurp|headlesschrome/i)

    "unmarked"
  end
end
