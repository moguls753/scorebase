module AvoToolsHelper
  def country_flag_emoji(code)
    return "" unless code.is_a?(String) && code.length == 2
    code.upcase.codepoints.map { |c| (c + 127397).chr(Encoding::UTF_8) }.join
  end

  def country_name(code)
    Avo::ToolsController::COUNTRY_NAMES[code] || code
  end

  def percentage(count, total)
    formatted_share(total.positive? ? count * 100.0 / total : nil)
  end

  def formatted_share(percent)
    return "—" if percent.nil?
    return "<0.1%" if percent.positive? && percent < 0.1

    number_to_percentage(percent, precision: 1)
  end

  def extract_score_id(path)
    path[%r{/scores/(\d+)}, 1]&.to_i
  end
end
