require 'fastlane/plugin/coreautomata/version'

module Fastlane
  module Coreautomata
    # Every action and helper in this plugin.
    def self.all_classes
      Dir[File.expand_path('**/{actions,helper}/*.rb', File.dirname(__FILE__))]
    end
  end
end

# By default we want to import all available actions and helpers
# A plugin can contain any number of actions and plugins
Fastlane::Coreautomata.all_classes.each do |current|
  require current
end
