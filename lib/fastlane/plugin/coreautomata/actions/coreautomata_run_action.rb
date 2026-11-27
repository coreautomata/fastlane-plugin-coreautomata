require 'fileutils'
require 'tempfile'
require 'fastlane/action'
require_relative '../helper/coreautomata_helper'

module Fastlane
  module Actions
    module SharedValues
      COREAUTOMATA_RUN_ID = :COREAUTOMATA_RUN_ID
      COREAUTOMATA_RUN_STATUS = :COREAUTOMATA_RUN_STATUS
      COREAUTOMATA_BOARD_URL = :COREAUTOMATA_BOARD_URL
      COREAUTOMATA_JUNIT_PATH = :COREAUTOMATA_JUNIT_PATH
      COREAUTOMATA_SUMMARY_PATH = :COREAUTOMATA_SUMMARY_PATH
    end

    # Runs CoreAutomata test cases on real devices through the CoreAutomata CLI and gates the lane.
    class CoreautomataRunAction < Action
      SELECTORS = [:tag, :cases, :folder, :smoke].freeze

      def self.run(params)
        helper = Helper::CoreautomataHelper
        api_key = params[:api_key].to_s
        UI.user_error!("Set COREAUTOMATA_API_KEY (or the api_key option) to a CoreAutomata API key with the read and run scopes.") if helper.blank?(api_key)

        version = helper.node_version
        unless version && helper.node_version_ok?(version)
          found = version ? " (found #{version})" : ""
          UI.user_error!("CoreAutomata needs Node.js 20.3 or newer with npx on PATH#{found}. Install it, for example from https://nodejs.org.")
        end

        options = {}
        available_options.each { |option| options[option.key] = params[option.key] }
        options[:app] = app_path(params)
        FileUtils.mkdir_p(File.dirname(options[:junit_path].to_s))
        FileUtils.mkdir_p(File.dirname(options[:summary_path].to_s)) unless helper.blank?(options[:summary_path])

        outputs = Tempfile.new(["coreautomata", ".env"])
        outputs.close
        args = helper.cli_args(options, outputs_file: outputs.path)
        env = helper.cli_env(api_key: api_key, base_url: params[:base_url])

        UI.message("Running CoreAutomata (#{params[:cli_package]}) for project #{params[:project]}")
        code = helper.run_cli(env, params[:cli_package], args) do |line|
          UI.command_output(helper.redact(line.chomp, api_key))
        end

        result = record_outputs(helper.parse_outputs(File.read(outputs.path)), options, code)
        finish(code, result)
      rescue Errno::ENOENT => e
        UI.user_error!("Could not start npx (#{e.message}). CoreAutomata needs Node.js 20.3 or newer with npx on PATH.")
      ensure
        outputs&.unlink
      end

      # `app`, or with `upload_app` the APK or IPA that gradle or gym built earlier in this lane.
      def self.app_path(params)
        app = params[:app]
        return app unless Helper::CoreautomataHelper.blank?(app)
        return nil unless params[:upload_app]

        context = Actions.lane_context
        built = context[SharedValues::GRADLE_APK_OUTPUT_PATH] if SharedValues.const_defined?(:GRADLE_APK_OUTPUT_PATH)
        built ||= context[SharedValues::IPA_OUTPUT_PATH] if SharedValues.const_defined?(:IPA_OUTPUT_PATH)
        UI.user_error!("upload_app: no APK or IPA from gradle or gym in this lane. Build first, or set app to the file.") if Helper::CoreautomataHelper.blank?(built)
        built
      end

      def self.record_outputs(values, options, code)
        summary = options[:summary_path]
        summary = nil unless !Helper::CoreautomataHelper.blank?(summary) && File.exist?(summary.to_s)
        context = Actions.lane_context
        context[SharedValues::COREAUTOMATA_RUN_ID] = values["COREAUTOMATA_RUN_ID"]
        context[SharedValues::COREAUTOMATA_RUN_STATUS] = values["COREAUTOMATA_RUN_STATUS"]
        context[SharedValues::COREAUTOMATA_BOARD_URL] = values["COREAUTOMATA_BOARD_URL"]
        context[SharedValues::COREAUTOMATA_JUNIT_PATH] = values["COREAUTOMATA_JUNIT_PATH"]
        context[SharedValues::COREAUTOMATA_SUMMARY_PATH] = summary
        {
          run_id: values["COREAUTOMATA_RUN_ID"],
          status: values["COREAUTOMATA_RUN_STATUS"],
          board_url: values["COREAUTOMATA_BOARD_URL"],
          passed: values["COREAUTOMATA_PASSED"].to_i,
          failed: values["COREAUTOMATA_FAILED"].to_i,
          flaky: values["COREAUTOMATA_FLAKY"].to_i,
          junit_path: values["COREAUTOMATA_JUNIT_PATH"],
          summary_path: summary,
          exit_code: code
        }
      end

      # CLI exit codes: 0 passed, 1 test failures, 2 usage or key error, 3 API or device
      # error (or queue timeout), 4 timeout.
      def self.finish(code, result)
        where = result[:board_url].to_s.empty? ? "" : " See #{result[:board_url]}"
        case code
        when 0
          UI.success("CoreAutomata run #{result[:run_id]}: #{result[:status]}.#{where}")
          result
        when 1
          UI.test_failure!("CoreAutomata: #{result[:failed]} test case(s) failed.#{where}")
        when 2
          UI.user_error!("CoreAutomata: the run could not start because of an option or API key problem (see the output above).")
        when 4
          build_failure!("CoreAutomata: timed out waiting for the run; it keeps running on the server.#{where}")
        else
          status = result[:status].to_s.empty? ? "" : " (#{result[:status]})"
          build_failure!("CoreAutomata: the run hit an API, device or infrastructure error#{status}.#{where}")
        end
      end

      # Call it directly: UI forwards to the shell through method_missing, so asking UI whether
      # it responds to build_failure! says no even though it works. fastlane 2.220 and newer
      # (the gemspec floor) always has it.
      def self.build_failure!(message)
        UI.build_failure!(message)
      end

      #####################################################
      # @!group Documentation
      #####################################################

      def self.description
        "Run CoreAutomata test cases on real Android and iOS devices and gate the lane on the result"
      end

      def self.details
        [
          "Runs test cases from your CoreAutomata project library on your paired devices through the",
          "CoreAutomata CLI (@coreautomata/cli, run with npx; needs Node.js 20.3 or newer), waits for the",
          "result and writes a JUnit report. CoreAutomata is a proprietary, commercial service: you need a",
          "CoreAutomata account and an API key with the read and run scopes in COREAUTOMATA_API_KEY."
        ].join(" ")
      end

      def self.authors
        ["CoreAutomata"]
      end

      def self.return_value
        "A hash with :run_id, :status, :board_url, :passed, :failed, :flaky, :junit_path, :summary_path and :exit_code."
      end

      def self.return_type
        :hash
      end

      def self.output
        [
          ['COREAUTOMATA_RUN_ID', 'The run id (nil when the run did not start)'],
          ['COREAUTOMATA_RUN_STATUS', 'passed, failed, cancelled, error, skipped, an open status or not_started'],
          ['COREAUTOMATA_BOARD_URL', "The run's page in CoreAutomata"],
          ['COREAUTOMATA_JUNIT_PATH', 'The JUnit XML report'],
          ['COREAUTOMATA_SUMMARY_PATH', 'The Markdown run summary']
        ]
      end

      def self.available_options
        selectors = lambda do |key|
          SELECTORS.reject { |other| other == key }.map(&:to_s)
        end
        [
          FastlaneCore::ConfigItem.new(key: :api_key,
                                       env_name: "COREAUTOMATA_API_KEY",
                                       description: "A CoreAutomata API key with the read and run scopes. Use the environment variable; never write the key in the Fastfile",
                                       sensitive: true,
                                       code_gen_sensitive: true,
                                       optional: false,
                                       type: String),
          FastlaneCore::ConfigItem.new(key: :project,
                                       env_name: "COREAUTOMATA_PROJECT",
                                       description: "The CoreAutomata project id",
                                       optional: false,
                                       type: String),
          FastlaneCore::ConfigItem.new(key: :tag,
                                       env_name: "COREAUTOMATA_TAG",
                                       description: "Run library cases with any of these tags (comma-separated or an array). Pick one of tag, cases, folder or smoke",
                                       optional: true,
                                       type: Array,
                                       conflicting_options: selectors.call(:tag).map(&:to_sym)),
          FastlaneCore::ConfigItem.new(key: :cases,
                                       env_name: "COREAUTOMATA_CASES",
                                       description: "Library case ids to run (comma-separated or an array)",
                                       optional: true,
                                       type: Array,
                                       conflicting_options: selectors.call(:cases).map(&:to_sym)),
          FastlaneCore::ConfigItem.new(key: :folder,
                                       env_name: "COREAUTOMATA_FOLDER",
                                       description: "A library folder id or \"/\"-path (includes subfolders)",
                                       optional: true,
                                       type: String,
                                       conflicting_options: selectors.call(:folder).map(&:to_sym)),
          FastlaneCore::ConfigItem.new(key: :smoke,
                                       env_name: "COREAUTOMATA_SMOKE",
                                       description: "Run the cases tagged smoke",
                                       optional: true,
                                       type: Boolean,
                                       conflicting_options: selectors.call(:smoke).map(&:to_sym)),
          FastlaneCore::ConfigItem.new(key: :build,
                                       env_name: "COREAUTOMATA_BUILD",
                                       description: "Build to run against (\"latest\" or a build id). Leave empty for the newest build with cases",
                                       optional: true,
                                       type: String,
                                       conflicting_options: [:app]),
          FastlaneCore::ConfigItem.new(key: :app,
                                       env_name: "COREAUTOMATA_APP",
                                       description: "An .apk, .xapk or .ipa to upload (carrying cases from the latest build) and install before the run",
                                       optional: true,
                                       type: String,
                                       conflicting_options: [:build]),
          FastlaneCore::ConfigItem.new(key: :upload_app,
                                       env_name: "COREAUTOMATA_UPLOAD_APP",
                                       description: "Upload the APK or IPA that gradle or gym built earlier in this lane",
                                       optional: true,
                                       default_value: false,
                                       type: Boolean),
          FastlaneCore::ConfigItem.new(key: :devices,
                                       env_name: "COREAUTOMATA_DEVICES",
                                       description: "\"auto\" or up to 5 device ids (comma-separated)",
                                       optional: true,
                                       default_value: "auto",
                                       type: String),
          FastlaneCore::ConfigItem.new(key: :base_url,
                                       env_name: "COREAUTOMATA_API_BASE",
                                       description: "API base URL. Leave empty for https://api.coreautomata.com",
                                       optional: true,
                                       type: String),
          FastlaneCore::ConfigItem.new(key: :wait,
                                       env_name: "COREAUTOMATA_WAIT",
                                       description: "Wait for the run to finish (needed for the result, the JUnit report and the lane status)",
                                       optional: true,
                                       default_value: true,
                                       type: Boolean),
          # No env_name: COREAUTOMATA_JUNIT_PATH and COREAUTOMATA_SUMMARY_PATH are output names.
          FastlaneCore::ConfigItem.new(key: :junit_path,
                                       description: "Where to write the JUnit XML report",
                                       optional: true,
                                       default_value: "fastlane/test_output/coreautomata-junit.xml",
                                       type: String),
          FastlaneCore::ConfigItem.new(key: :summary_path,
                                       description: "Where to write the Markdown run summary",
                                       optional: true,
                                       default_value: "fastlane/test_output/coreautomata-summary.md",
                                       type: String),
          FastlaneCore::ConfigItem.new(key: :fail_on,
                                       env_name: "COREAUTOMATA_FAIL_ON",
                                       description: "\"failed\" fails the lane on test failures; \"never\" only fails on errors",
                                       optional: true,
                                       default_value: "failed",
                                       type: String,
                                       verify_block: proc do |value|
                                         UI.user_error!("fail_on must be failed or never") unless %w(failed never).include?(value.to_s)
                                       end),
          FastlaneCore::ConfigItem.new(key: :timeout,
                                       env_name: "COREAUTOMATA_TIMEOUT",
                                       description: "Seconds to wait once the run started (default 3600); timeout + queue_timeout + upload must fit your CI's job limit",
                                       optional: true,
                                       type: Integer),
          FastlaneCore::ConfigItem.new(key: :queue_timeout,
                                       env_name: "COREAUTOMATA_QUEUE_TIMEOUT",
                                       description: "Seconds to keep retrying while the key's run limit or the device is busy (default 900)",
                                       optional: true,
                                       type: Integer),
          FastlaneCore::ConfigItem.new(key: :idempotency_key,
                                       env_name: "COREAUTOMATA_IDEMPOTENCY_KEY",
                                       description: "Leave empty to derive one from the CI build (Bitrise, Codemagic, GitLab CI, Jenkins, GitHub Actions)",
                                       optional: true,
                                       type: String),
          FastlaneCore::ConfigItem.new(key: :cli_package,
                                       env_name: "COREAUTOMATA_CLI_PACKAGE",
                                       description: "The CLI package to run with npx. Defaults to the exact version this plugin was tested with",
                                       optional: true,
                                       default_value: Helper::CoreautomataHelper::DEFAULT_CLI_PACKAGE,
                                       type: String)
        ]
      end

      def self.example_code
        [
          'gradle(task: "assembleRelease")
          coreautomata_run(project: "<project_id>", smoke: true, upload_app: true)',
          'coreautomata_run(project: "<project_id>", tag: ["login", "checkout"], fail_on: "never")
          UI.message(lane_context[SharedValues::COREAUTOMATA_BOARD_URL])'
        ]
      end

      def self.category
        :testing
      end

      def self.is_supported?(platform)
        [:ios, :android].include?(platform)
      end
    end
  end
end
