require "./spec_helper"

private enum BlockGlobalVariableReuseExpectation
  FinalValue
  ConcurrentValues
end

private enum CapturedArgsOrderingExpectation
  # When running concurrently, the order is not guaranteed (AnyOrder)
  Ordered
  AnyOrder
end

private record EvalConfig,
  name : String,
  env : Process::Env,
  args : Array(String),
  setup_code : String,
  block_global_variable_reuse_expectation : BlockGlobalVariableReuseExpectation,
  captured_args_ordering_expectation : CapturedArgsOrderingExpectation

private def assert_block_example_with_no_exception!(config : EvalConfig)
  status, output, error = crystal_eval_code(<<-END, env: config.env, args: config.args)
    require "./src/spawn-bang"
    #{config.setup_code}
    ch = Channel(Nil).new
    spawn! { ch.send(nil) }
    ch.receive
    puts "Finished!"
  END

  status.exit_code.should eq(0)
  output.should eq("Finished!\n")
  error.should eq("")

  {status, output, error}
end

private def assert_block_example_with_exception!(config : EvalConfig)
  status, output, error = crystal_eval_code(<<-END, env: config.env, args: config.args)
    require "./src/spawn-bang"
    #{config.setup_code}
    ch = Channel(Nil).new
    spawn! { raise ArgumentError.new("Nope"); ch.send(nil) }
    ch.receive
    puts "Finished!"
  END

  status.exit_code.should eq(1)
  output.should eq("")
  error.lines.should contain("Unhandled exception in spawn!: Nope (ArgumentError)")
  error.lines.last.should eq("spawn!: Fatal. Dying...")

  {status, output, error}
end

private def assert_block_example_with_global_variable_reuse!(config : EvalConfig)
  status, output, error = crystal_eval_code(<<-END, env: config.env, args: config.args)
    require "./src/spawn-bang"
    #{config.setup_code}
    ch = Channel(Int32).new
    i = 0
    while i < 10
      spawn! { ch.send(i) }
      i += 1
    end

    10.times { puts ch.receive }
    puts "Finished!"
  END

  status.exit_code.should eq(0)
  # output will be "10\n10\n10\n10\n10\nFinished!\n" without multithreading, but may vary with multithreading enabled!
  output.lines.size.should eq(11)
  output.lines.last.should eq("Finished!")
  error.should eq("")

  {status, output, error}
end

private def assert_macro_example_with_no_exception!(config : EvalConfig)
  status, output, error = crystal_eval_code(<<-END, env: config.env, args: config.args)
    require "./src/spawn-bang"
    #{config.setup_code}
    ch = Channel(Nil).new
    def send_nil(channel)
      channel.send(nil)
    end
    spawn!(send_nil(ch))
    ch.receive
    puts "Finished!"
  END

  status.exit_code.should eq(0)
  output.should eq("Finished!\n")
  error.should eq("")

  {status, output, error}
end

private def assert_macro_example_with_exception!(config : EvalConfig)
  status, output, error = crystal_eval_code(<<-END, env: config.env, args: config.args)
    require "./src/spawn-bang"
    #{config.setup_code}
    ch = Channel(Nil).new
    def send_nil(channel)
      raise ArgumentError.new("Nope")
      channel.send(nil)
    end
    spawn!(send_nil(ch))
    ch.receive
    puts "Finished!"
  END

  status.exit_code.should eq(1)
  output.should eq("")
  error.lines.should contain("Unhandled exception in spawn!: Nope (ArgumentError)")
  error.lines.last.should eq("spawn!: Fatal. Dying...")

  {status, output, error}
end

private def assert_macro_example_with_captured_args!(config : EvalConfig)
  status, output, error = crystal_eval_code(<<-END, env: config.env, args: config.args)
    require "./src/spawn-bang"
    #{config.setup_code}
    ch = Channel(Int32).new
    def send_value(channel, value)
      channel.send(value)
    end
    i = 0
    while i < 10
      spawn!(send_value(ch, i))
      i += 1
    end

    10.times { puts ch.receive }
    puts "Finished!"
  END

  status.exit_code.should eq(0)
  # output will be "0\n1\n2\n3\n4\n5\n6\n7\n8\n9\nFinished!\n" without multithreading, but the order may vary with multithreading enabled!
  output.lines.size.should eq(11)
  output.lines.last.should eq("Finished!")
  error.should eq("")

  {status, output, error}
end

private def spawn_bang_examples(config : EvalConfig)
  describe config.name do
    describe "block mode: spawn! { ... }" do
      it "spawns when there's no exception" do
        assert_block_example_with_no_exception!(config)
      end

      it "dies when there's an exception" do
        assert_block_example_with_exception!(config)
      end

      it "reuses a global variable, matching spawn" do
        _status, output, _error = assert_block_example_with_global_variable_reuse!(config)

        case config.block_global_variable_reuse_expectation
        when BlockGlobalVariableReuseExpectation::FinalValue
          # When not concurrent, the spawned blocks will only start executing after they're all spawned, so i=10 already.
          output.should eq(("10\n" * 10) + "Finished!\n")
        when BlockGlobalVariableReuseExpectation::ConcurrentValues
          # When concurrent, the spawned blocks may start executing before i=10, so we really have no guarantee of their values!
          values = output.lines.first(10).map(&.to_i)
          values.each do |value|
            value.should be >= 0
            value.should be <= 10
          end
        end
      end
    end

    describe "macro call mode: spawn!(...)" do
      it "spawns when there's no exception" do
        assert_macro_example_with_no_exception!(config)
      end

      it "dies when there's an exception" do
        assert_macro_example_with_exception!(config)
      end

      it "captures the current value of all call arguments, matching spawn" do
        _status, output, _error = assert_macro_example_with_captured_args!(config)
        expected = (0..9).map(&.to_s) + ["Finished!"]

        case config.captured_args_ordering_expectation
        when CapturedArgsOrderingExpectation::Ordered
          output.lines.should eq(expected)
        when CapturedArgsOrderingExpectation::AnyOrder
          output.lines.sort.should eq(expected.sort)
        end
      end
    end
  end
end

# Run the same examples with different Crystal configurations:
configs = [
  EvalConfig.new(
    name: "Default Crystal config",
    env: nil,
    args: Array(String).new,
    setup_code: "",
    block_global_variable_reuse_expectation: BlockGlobalVariableReuseExpectation::FinalValue,
    captured_args_ordering_expectation: CapturedArgsOrderingExpectation::Ordered
  ),
  EvalConfig.new(
    name: "-Dpreview_mt CRYSTAL_WORKERS=1",
    env: {"CRYSTAL_WORKERS" => "1"},
    args: ["-Dpreview_mt"],
    setup_code: "",
    block_global_variable_reuse_expectation: BlockGlobalVariableReuseExpectation::FinalValue,
    captured_args_ordering_expectation: CapturedArgsOrderingExpectation::AnyOrder
  ),
  EvalConfig.new(
    name: "-Dpreview_mt CRYSTAL_WORKERS=4",
    env: {"CRYSTAL_WORKERS" => "4"},
    args: ["-Dpreview_mt"],
    setup_code: "",
    block_global_variable_reuse_expectation: BlockGlobalVariableReuseExpectation::ConcurrentValues,
    captured_args_ordering_expectation: CapturedArgsOrderingExpectation::AnyOrder
  ),
  EvalConfig.new(
    name: "-Dwithout_mt",
    env: nil,
    args: ["-Dwithout_mt"],
    setup_code: "",
    block_global_variable_reuse_expectation: BlockGlobalVariableReuseExpectation::FinalValue,
    captured_args_ordering_expectation: CapturedArgsOrderingExpectation::Ordered
  ),
]

{% if compare_versions(Crystal::VERSION, "1.21.0") >= 0 %}
  # On 1.21.0, the default starts at 1 worker (per https://crystal-lang.org/2026/07/12/releasing-execution-contexts/),
  # but we can explicitly raise it.
  configs << EvalConfig.new(
    name: "Default execution context resized to CRYSTAL_WORKERS=4",
    env: {"CRYSTAL_WORKERS" => "4"},
    args: Array(String).new,
    setup_code: "Fiber::ExecutionContext.default.resize(Fiber::ExecutionContext.default_workers_count)\nraise \"Unexpected worker count\" if Fiber::ExecutionContext.default.capacity != 4",
    block_global_variable_reuse_expectation: BlockGlobalVariableReuseExpectation::ConcurrentValues,
    captured_args_ordering_expectation: CapturedArgsOrderingExpectation::AnyOrder
  )
{% end %}

describe "spawn!" do
  configs.each do |config|
    spawn_bang_examples(config)
  end
end
