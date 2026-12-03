# frozen_string_literal: true

class SmartSearchCatalogueStats
  # mLateOn uses Python str.strip(); SQLite's default trim removes only ASCII spaces.
  STRIP_CHARS = [ *9..13, *28..32, 0x85, 0xA0, 0x1680, *0x2000..0x200A,
                  0x2028, 0x2029, 0x202F, 0x205F, 0x3000 ].pack("U*").freeze

  def self.by_source
    counts = Arel.sql(<<~SQL, spaces: STRIP_CHARS)
      COUNT(*) AS active_editions,
      COUNT(*) FILTER (WHERE rag_status IN ('templated', 'indexed')
                       AND trim(search_text, :spaces) <> '') AS prepared,
      COUNT(*) FILTER (WHERE rag_status = 'ready'
                       AND nullif(trim(search_text, :spaces), '') IS NULL) AS awaiting_text,
      COUNT(*) FILTER (WHERE rag_status = 'failed') AS failed
    SQL
    Score.active.group(:source).order(:source).select(:source, counts)
  end
end
