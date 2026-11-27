lib = File.expand_path('lib', __dir__)
$LOAD_PATH.unshift(lib) unless $LOAD_PATH.include?(lib)
require 'fastlane/plugin/coreautomata/version'

Gem::Specification.new do |spec|
  spec.name          = 'fastlane-plugin-coreautomata'
  spec.version       = Fastlane::Coreautomata::VERSION
  spec.author        = 'CoreAutomata'
  spec.email         = 'support@coreautomata.com'

  spec.summary       = 'Run CoreAutomata test cases on real Android and iOS devices and gate the lane on the result.'
  spec.description   = 'A thin wrapper around the CoreAutomata CLI (@coreautomata/cli, run with npx). ' \
                       'CoreAutomata is a proprietary, commercial service and needs a CoreAutomata account; ' \
                       'this plugin itself is MIT-licensed.'
  spec.homepage      = 'https://github.com/coreautomata/fastlane-plugin-coreautomata'
  spec.license       = 'MIT'

  spec.metadata = {
    'homepage_uri' => spec.homepage,
    'source_code_uri' => spec.homepage,
    'bug_tracker_uri' => "#{spec.homepage}/issues",
    'documentation_uri' => "#{spec.homepage}#readme",
    'rubygems_mfa_required' => 'true'
  }

  spec.files         = Dir['lib/**/*'] + %w(README.md LICENSE)
  spec.require_paths = ['lib']

  spec.required_ruby_version = '>= 2.6'

  # The CLI is an npm package, not a gem: there are no runtime gem dependencies beyond fastlane.
  spec.add_development_dependency('bundler')
  spec.add_development_dependency('fastlane', '>= 2.220.0')
  spec.add_development_dependency('rake')
  spec.add_development_dependency('rspec')
  spec.add_development_dependency('rspec_junit_formatter')
  spec.add_development_dependency('rubocop', '1.50.2')
  spec.add_development_dependency('rubocop-performance')
  spec.add_development_dependency('rubocop-require_tools')
end
