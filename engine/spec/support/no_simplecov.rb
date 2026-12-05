# frozen_string_literal: true

# Skips upstream's unconditional SimpleCov.start (50k+ core lines and HTML
# report generation on every run) unless COVERAGE=1 is requested explicitly.
if ENV['COVERAGE'] != '1'
  begin
    require 'simplecov'
    SimpleCov.singleton_class.prepend(
      Module.new do
        def start(*, **, &)
          false
        end
      end
    )
  rescue LoadError
    nil
  end
end
