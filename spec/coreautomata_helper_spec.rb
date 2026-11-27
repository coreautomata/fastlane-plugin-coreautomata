describe Fastlane::Helper::CoreautomataHelper do
  let(:helper) { described_class }

  describe '.node_version_ok?' do
    it 'accepts Node.js 20.3 or newer' do
      expect(helper.node_version_ok?("v20.3.0")).to be(true)
      expect(helper.node_version_ok?("v22.9.0")).to be(true)
      expect(helper.node_version_ok?("24.13.1")).to be(true)
    end

    it 'refuses older or unreadable versions' do
      expect(helper.node_version_ok?("v20.2.9")).to be(false)
      expect(helper.node_version_ok?("v18.20.4")).to be(false)
      expect(helper.node_version_ok?("")).to be(false)
      expect(helper.node_version_ok?(nil)).to be(false)
    end
  end

  describe '.cli_args' do
    it 'builds one argv element per value and never includes the key' do
      args = helper.cli_args({
                               project: "proj-1",
        tag: ["smoke", "login"],
        app: "build/app release.apk",
        devices: "pixel-7,pixel-8",
        fail_on: "never",
        junit_path: "fastlane/test_output/coreautomata-junit.xml",
        summary_path: "fastlane/test_output/coreautomata-summary.md",
        wait: true,
        timeout: 1200,
        queue_timeout: 60,
        idempotency_key: "release-42",
        api_key: ['cai', 'should_never_appear'].join('_')
                             }, outputs_file: "/tmp/out.env")
      expect(args).to eq([
                           "run", "--project", "proj-1", "--devices", "pixel-7,pixel-8", "--fail-on", "never",
                           "--junit", "fastlane/test_output/coreautomata-junit.xml", "--outputs-file", "/tmp/out.env",
                           "--summary-md", "fastlane/test_output/coreautomata-summary.md",
                           "--tag", "smoke,login", "--app", "build/app release.apk", "--wait",
                           "--timeout", "1200", "--queue-timeout", "60", "--idempotency-key", "release-42"
                         ])
      expect(args.join(" ")).not_to include("cai_")
      expect(args).not_to include("--api-key")
    end

    it 'adds --smoke only for true and --wait unless wait is false' do
      args = helper.cli_args({ project: "p", smoke: true, wait: false, junit_path: "j.xml" }, outputs_file: "o")
      expect(args).to include("--smoke")
      expect(args).not_to include("--wait")
      expect(args).to include("--devices", "auto", "--fail-on", "failed")
    end

    it 'keeps shell metacharacters as plain data' do
      args = helper.cli_args({ project: "p", folder: "Regression/$(rm -rf ~); x", junit_path: "j.xml" }, outputs_file: "o")
      expect(args[args.index("--folder") + 1]).to eq("Regression/$(rm -rf ~); x")
    end
  end

  describe '.cli_env' do
    it 'puts the key and the base URL only in the environment' do
      key = ['cai', 'env_key'].join('_')
      expect(helper.cli_env(api_key: key, base_url: "http://127.0.0.1:9")).to eq(
        "COREAUTOMATA_API_KEY" => key, "COREAUTOMATA_API_BASE" => "http://127.0.0.1:9"
      )
      expect(helper.cli_env(api_key: key, base_url: "")).to eq("COREAUTOMATA_API_KEY" => key)
    end
  end

  describe '.parse_outputs' do
    it 'reads the COREAUTOMATA_* lines and ignores everything else' do
      text = "COREAUTOMATA_RUN_ID=plan-1\nCOREAUTOMATA_RUN_STATUS=passed\nPATH=/evil\n" \
             "COREAUTOMATA_BOARD_URL=https://app.example/runs/1?a=b\nCOREAUTOMATA_PASSED=2\n"
      expect(helper.parse_outputs(text)).to eq(
        "COREAUTOMATA_RUN_ID" => "plan-1",
        "COREAUTOMATA_RUN_STATUS" => "passed",
        "COREAUTOMATA_BOARD_URL" => "https://app.example/runs/1?a=b",
        "COREAUTOMATA_PASSED" => "2"
      )
    end
  end

  describe '.redact' do
    it 'hides the key and key-shaped strings' do
      shaped = ['cai', 'abcdefgh12345'].join('_')
      expect(helper.redact("key #{shaped} and secret", "secret")).to eq("key cai_*** and ***")
    end
  end
end
