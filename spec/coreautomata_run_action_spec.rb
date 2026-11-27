describe Fastlane::Actions::CoreautomataRunAction do
  let(:helper) { Fastlane::Helper::CoreautomataHelper }
  # Built at runtime so no key-shaped literal sits in the repository.
  let(:key) { ['cai', 'spec_key_0123456789abcdef'].join('_') }
  let(:calls) { [] }

  def outputs(status, run_id: "plan-1", failed: 0)
    "COREAUTOMATA_RUN_ID=#{run_id}\nCOREAUTOMATA_RUN_STATUS=#{status}\n" \
      "COREAUTOMATA_BOARD_URL=https://app.example/runs/1\nCOREAUTOMATA_PASSED=2\n" \
      "COREAUTOMATA_FAILED=#{failed}\nCOREAUTOMATA_FLAKY=0\n" \
      "COREAUTOMATA_JUNIT_PATH=fastlane/test_output/coreautomata-junit.xml\n"
  end

  def stub_cli(code, text)
    allow(helper).to receive(:node_version).and_return("v24.1.0")
    allow(helper).to receive(:run_cli) do |env, package, args|
      calls << { env: env, package: package, args: args }
      File.write(args[args.index("--outputs-file") + 1], text)
      code
    end
  end

  def run_lane(options)
    Fastlane::FastFile.new.parse("lane :test do
      coreautomata_run(#{options})
    end").runner.execute(:test)
  end

  before do
    @saved_key = ENV["COREAUTOMATA_API_KEY"]
    ENV["COREAUTOMATA_API_KEY"] = key
  end

  after do
    ENV["COREAUTOMATA_API_KEY"] = @saved_key
    Fastlane::Actions.lane_context.clear
  end

  it 'runs the pinned CLI with the key only in the child environment' do
    stub_cli(0, outputs("passed"))
    result = run_lane('project: "proj-1", smoke: true')

    expect(calls.length).to eq(1)
    expect(calls[0][:package]).to eq("@coreautomata/cli@0.4.0")
    expect(calls[0][:env]).to eq("COREAUTOMATA_API_KEY" => key)
    expect(calls[0][:args]).to include("run", "--project", "proj-1", "--smoke", "--wait")
    expect(calls[0][:args].join(" ")).not_to include(key)
    expect(result).to include(run_id: "plan-1", status: "passed", passed: 2, exit_code: 0)
    expect(Fastlane::Actions.lane_context[Fastlane::Actions::SharedValues::COREAUTOMATA_RUN_STATUS]).to eq("passed")
    expect(Fastlane::Actions.lane_context[Fastlane::Actions::SharedValues::COREAUTOMATA_BOARD_URL]).to eq("https://app.example/runs/1")
  end

  it 'maps exit 1 to a test failure and still sets the lane context' do
    stub_cli(1, outputs("failed", failed: 1))
    expect { run_lane('project: "proj-1", tag: "smoke"') }.to(raise_error do |e|
      expect(e.class).to eq(FastlaneCore::Interface::FastlaneTestFailure)
      expect(e.message).to include("1 test case(s) failed")
    end)
    expect(Fastlane::Actions.lane_context[Fastlane::Actions::SharedValues::COREAUTOMATA_RUN_STATUS]).to eq("failed")
  end

  it 'maps exit 2 to a user error' do
    stub_cli(2, outputs("not_started", run_id: ""))
    expect { run_lane('project: "proj-1", smoke: true') }.to(raise_error do |e|
      expect(e.class).to eq(FastlaneCore::Interface::FastlaneError)
    end)
  end

  [3, 4].each do |code|
    it "maps exit #{code} to a build failure" do
      stub_cli(code, outputs("error"))
      expect { run_lane('project: "proj-1", smoke: true') }.to(raise_error do |e|
        expect(e.class).to eq(FastlaneCore::Interface::FastlaneBuildFailure)
      end)
    end
  end

  it 'uploads the APK gradle built with upload_app' do
    stub_cli(0, outputs("passed"))
    Fastlane::Actions.lane_context[Fastlane::Actions::SharedValues::GRADLE_APK_OUTPUT_PATH] = "app/build/outputs/apk/release/app-release.apk"
    run_lane('project: "proj-1", smoke: true, upload_app: true')
    args = calls[0][:args]
    expect(args[args.index("--app") + 1]).to eq("app/build/outputs/apk/release/app-release.apk")
  end

  it 'refuses upload_app without a built app' do
    stub_cli(0, outputs("passed"))
    expect { run_lane('project: "proj-1", smoke: true, upload_app: true') }.to raise_error(FastlaneCore::Interface::FastlaneError, /upload_app/)
    expect(calls).to be_empty
  end

  it 'refuses two selectors' do
    stub_cli(0, outputs("passed"))
    expect { run_lane('project: "proj-1", smoke: true, tag: "login"') }.to raise_error(FastlaneCore::Interface::FastlaneError, /conflict/i)
    expect(calls).to be_empty
  end

  it 'refuses an old Node.js before running anything' do
    allow(helper).to receive(:node_version).and_return("v18.20.4")
    expect(helper).not_to receive(:run_cli)
    expect { run_lane('project: "proj-1", smoke: true') }.to raise_error(FastlaneCore::Interface::FastlaneError, /Node.js 20.3/)
  end

  it 'refuses an empty key' do
    ENV.delete("COREAUTOMATA_API_KEY")
    expect(helper).not_to receive(:run_cli)
    config = FastlaneCore::Configuration.create(described_class.available_options, { api_key: " ", project: "proj-1", smoke: true })
    expect { described_class.run(config) }.to raise_error(FastlaneCore::Interface::FastlaneError, /COREAUTOMATA_API_KEY/)
  end

  it 'passes the base URL through the environment' do
    stub_cli(0, outputs("passed"))
    run_lane('project: "proj-1", smoke: true, base_url: "http://127.0.0.1:9"')
    expect(calls[0][:env]).to eq("COREAUTOMATA_API_KEY" => key, "COREAUTOMATA_API_BASE" => "http://127.0.0.1:9")
  end

  it 'is supported on iOS and Android' do
    expect(described_class.is_supported?(:ios)).to be(true)
    expect(described_class.is_supported?(:android)).to be(true)
    expect(described_class.is_supported?(:mac)).to be(false)
  end

  it 'marks the key option sensitive' do
    option = described_class.available_options.find { |o| o.key == :api_key }
    expect(option.sensitive).to be(true)
    expect(option.env_name).to eq("COREAUTOMATA_API_KEY")
  end
end
