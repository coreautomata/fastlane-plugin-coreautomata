require 'open3'
require 'fastlane_core/ui/ui'

module Fastlane
  UI = FastlaneCore::UI unless Fastlane.const_defined?(:UI)

  module Helper
    # Builds the CoreAutomata CLI command line, runs it without a shell and reads its outputs file.
    class CoreautomataHelper
      # The exact CLI version this plugin release was tested with.
      DEFAULT_CLI_PACKAGE = "@coreautomata/cli@0.4.0".freeze
      MIN_NODE = [20, 3].freeze
      # The names `coreautomata run --outputs-file` writes.
      OUTPUT_NAMES = %w(
        COREAUTOMATA_RUN_ID
        COREAUTOMATA_RUN_STATUS
        COREAUTOMATA_BOARD_URL
        COREAUTOMATA_PASSED
        COREAUTOMATA_FAILED
        COREAUTOMATA_FLAKY
        COREAUTOMATA_JUNIT_PATH
      ).freeze

      # True for Node.js 20.3 or newer ("v24.1.0", "20.3.0").
      def self.node_version_ok?(version)
        match = /\Av?(\d+)\.(\d+)/.match(version.to_s.strip)
        return false unless match

        major = match[1].to_i
        minor = match[2].to_i
        major > MIN_NODE[0] || (major == MIN_NODE[0] && minor >= MIN_NODE[1])
      end

      # `node --version`, or nil when Node.js is not installed.
      def self.node_version
        out, status = Open3.capture2e("node", "--version")
        status.success? ? out.strip : nil
      rescue SystemCallError
        nil
      end

      def self.blank?(value)
        value.nil? || value.to_s.strip.empty?
      end

      # A list option (Array or comma-separated String) as the CLI's comma-separated form.
      def self.list(value)
        value.kind_of?(Array) ? value.map(&:to_s).join(",") : value.to_s
      end

      # The `coreautomata run` arguments. Every value is its own argv element; nothing goes
      # through a shell. The API key is never an argument.
      def self.cli_args(options, outputs_file:)
        args = [
          "run",
          "--project", options[:project].to_s,
          "--devices", (blank?(options[:devices]) ? "auto" : options[:devices].to_s),
          "--fail-on", (blank?(options[:fail_on]) ? "failed" : options[:fail_on].to_s),
          "--junit", options[:junit_path].to_s,
          "--outputs-file", outputs_file
        ]
        args += ["--summary-md", options[:summary_path].to_s] unless blank?(options[:summary_path])
        args += ["--tag", list(options[:tag])] unless blank?(list(options[:tag]))
        args += ["--cases", list(options[:cases])] unless blank?(list(options[:cases]))
        args += ["--folder", options[:folder].to_s] unless blank?(options[:folder])
        args << "--smoke" if options[:smoke] == true
        args += ["--build", options[:build].to_s] unless blank?(options[:build])
        args += ["--app", options[:app].to_s] unless blank?(options[:app])
        args << "--wait" unless options[:wait] == false
        args += ["--timeout", options[:timeout].to_s] unless blank?(options[:timeout])
        args += ["--queue-timeout", options[:queue_timeout].to_s] unless blank?(options[:queue_timeout])
        args += ["--idempotency-key", options[:idempotency_key].to_s] unless blank?(options[:idempotency_key])
        args
      end

      # The environment for the CLI: the key goes only here, never on the command line.
      def self.cli_env(api_key:, base_url: nil)
        env = { "COREAUTOMATA_API_KEY" => api_key.to_s }
        env["COREAUTOMATA_API_BASE"] = base_url.to_s unless blank?(base_url)
        env
      end

      # `NAME=value` lines from the outputs file (the last value of a name wins).
      def self.parse_outputs(text)
        values = {}
        text.to_s.each_line do |line|
          name, value = line.chomp.split("=", 2)
          values[name] = value.to_s if OUTPUT_NAMES.include?(name)
        end
        values
      end

      # Hide the key (and anything shaped like a CoreAutomata key) in a line of CLI output.
      def self.redact(line, api_key)
        # The CLI prints UTF-8; read it as such even under LANG=C, and replace invalid bytes.
        text = line.to_s.dup.force_encoding(Encoding::UTF_8).scrub("?")
        text = text.gsub(api_key.to_s, "***") unless blank?(api_key)
        text.gsub(/cai_[A-Za-z0-9_-]{8,}/, "cai_***")
      end

      # Run `npx --yes --package=<package> -- coreautomata <args>` with `env` added to the
      # environment, yield each output line and return the exit code (3 if it died by a signal).
      def self.run_cli(env, package, args)
        argv = ["npx", "--yes", "--package=#{package}", "--", "coreautomata"] + args
        Open3.popen2e(env, *argv) do |stdin, output, wait_thread|
          stdin.close
          output.set_encoding(Encoding::UTF_8)
          output.each_line { |line| yield(line) if block_given? }
          status = wait_thread.value
          status.exitstatus.nil? ? 3 : status.exitstatus
        end
      end
    end
  end
end
