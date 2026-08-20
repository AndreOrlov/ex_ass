exclude =
  case System.get_env("ORACLE") do
    nil -> [:oracle, :smoke]
    _ -> [:smoke]
  end

ExUnit.start(exclude: exclude)
