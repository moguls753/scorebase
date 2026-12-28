# frozen_string_literal: true

# Only for the nameWithOctave bounds emitted by rag/extract.py, not catalogue text.
module Music21PitchRange
  SEMITONES = { "C" => 0, "D" => 2, "E" => 4, "F" => 5, "G" => 7, "A" => 9, "B" => 11 }.freeze
  GERMAN_NAMES = {
    "C" => %w[C Ces Ceses], "D" => %w[D Des Deses], "E" => %w[E Es Eses], "F" => %w[F Fes Feses],
    "G" => %w[G Ges Geses], "A" => %w[A As Ases], "B" => %w[H B Heses]
  }.freeze

  Pitch = Data.define(:step, :accidental, :octave) do
    def midi
      (octave + 1) * 12 + SEMITONES.fetch(step) + accidental.count("#") - accidental.count("b")
    end

    def scientific
      "#{step}#{accidental}#{octave}"
    end

    def helmholtz
      name = GERMAN_NAMES.fetch(step).fetch(accidental.count("b")) + "is" * accidental.count("#")
      octave < 3 ? name + "," * (2 - octave) : name.downcase + "'" * (octave - 3)
    end
  end

  def self.parse(low, high, semitones: nil)
    pairs = readings(low).product(readings(high))
    pairs.select! { |bottom, top| top.midi - bottom.midi == semitones } unless semitones.nil?
    return unless pairs.one?

    # D---1 can also be a triple flat in octave 1. Count that reading for ambiguity, not display.
    pair = pairs.first
    return if pair.any? { |pitch| pitch.accidental.length > 2 }

    pair if pair.first.midi <= pair.last.midi
  end

  def self.readings(value)
    return [] unless value.is_a?(String)
    match = value.match(/\A([A-Ga-g])(##?|bb?|-{1,3})?(-1|\d)\z/)
    return [] unless match

    step, signs, octave = match.captures
    accidental = signs.to_s.tr("-", "b")
    pitches = [Pitch.new(step.upcase, accidental, octave.to_i)]
    # C-1 can mean C-flat 1 or C in octave -1. Only the independently measured
    # pitch-space distance can distinguish these without guessing.
    if octave == "1" && signs&.end_with?("-")
      pitches << Pitch.new(step.upcase, accidental.chop, -1)
    end
    pitches.select { |pitch| pitch.midi.between?(0, 127) }
  end
  private_class_method :readings
end
