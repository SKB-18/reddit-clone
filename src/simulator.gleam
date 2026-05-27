import argv
import client_actor.{
  type ClientMessage, type UserActivity, GetMetrics as ClientGetMetrics,
  PerformActions, Shutdown as ClientShutdown, SimulateConnections, UserActivity,
}
import engine.{
  type EngineMessage, type SubredditId, type UserId, CreateSubreddit, GetMetrics,
  GetStats, GetSubredditInfo, JoinSubreddit, RegisterAccount, Shutdown,
}
import gleam/erlang/process.{type Subject}
import gleam/float
import gleam/int
import gleam/io
import gleam/list
import gleam/result
import gleam/string

// ============== CONFIGURATION ==============

pub type SimConfig {
  SimConfig(
    num_users: Int,
    num_subreddits: Int,
    simulation_rounds: Int,
    zipf_parameter: Float,
    actions_per_round: Int,
    connection_change_probability: Float,
    num_client_actors: Int,
  )
}

// ============== MAIN ENTRY POINT ==============

pub fn main() {
  io.println("===============================================")
  io.println("   REDDIT CLONE ENGINE + SIMULATOR (Part I)   ")
  io.println("===============================================\n")

  let assert Ok(engine_subject) = engine.start_engine()
  io.println("✓ Engine started successfully\n")

  // Parse command line arguments or use defaults
  let config = parse_config_from_args(argv.load().arguments)

  io.println(">>> Configuration:")
  io.println(string.concat(["  Users: ", int.to_string(config.num_users)]))
  io.println(
    string.concat(["  Subreddits: ", int.to_string(config.num_subreddits)]),
  )
  io.println(
    string.concat(["  Rounds: ", int.to_string(config.simulation_rounds)]),
  )
  io.println(
    string.concat(["  Zipf Parameter: ", float.to_string(config.zipf_parameter)]),
  )
  io.println(
    string.concat(["  Actions/Round: ", int.to_string(config.actions_per_round)]),
  )
  io.println(
    string.concat([
      "  Connection Probability: ",
      float.to_string(config.connection_change_probability),
    ]),
  )
  io.println(
    string.concat([
      "  Client Actors: ",
      int.to_string(config.num_client_actors),
    ]),
  )
  io.println("")

  let start_time = get_timestamp()
  run_simulation(engine_subject, config, start_time)
  let end_time = get_timestamp()

  print_performance_report(engine_subject, start_time, end_time)

  process.sleep(500)
  process.send(engine_subject, Shutdown)
  io.println("\n✓ Simulation complete. Engine shutdown.")
}

// ============== SIMULATION ORCHESTRATION ==============

fn run_simulation(
  engine: Subject(EngineMessage),
  config: SimConfig,
  _start_time: Int,
) -> Nil {
  io.println(">>> Phase 1: User Registration")
  let users = register_users(engine, config.num_users)
  io.println(
    string.concat([
      "  Registered ",
      int.to_string(list.length(users)),
      " users\n",
    ]),
  )

  io.println(">>> Phase 2: Subreddit Creation")
  let assert Ok(creator) = list.first(users)
  let subreddits = create_subreddits(engine, creator, config.num_subreddits)
  io.println(
    string.concat([
      "  Created ",
      int.to_string(list.length(subreddits)),
      " subreddits\n",
    ]),
  )

  io.println(">>> Phase 3: Zipf Distribution of Members")
  let zipf_ranks =
    generate_zipf_distribution(
      list.length(subreddits),
      config.zipf_parameter,
      list.length(users),
    )
  distribute_users_zipf(engine, users, subreddits, zipf_ranks)
  print_subreddit_distribution(engine, subreddits)

  io.println("\n>>> Phase 4: Spawn Client Actors")
  let user_activities = initialize_activities(users, zipf_ranks)
  let client_actors =
    spawn_client_actors(
      engine,
      user_activities,
      subreddits,
      config.num_client_actors,
    )
  io.println(
    string.concat([
      "  Spawned ",
      int.to_string(list.length(client_actors)),
      " client actors\n",
    ]),
  )

  io.println(">>> Phase 5: Activity Simulation (Parallel)")
  simulate_rounds_parallel(client_actors, config, 0)

  io.println("\n>>> Phase 6: Client Metrics Collection")
  collect_client_metrics(client_actors)

  io.println("\n>>> Phase 7: Shutdown Client Actors")
  shutdown_clients(client_actors)

  io.println("\n>>> Phase 8: Final Statistics")
  print_final_stats(engine)
}

// ============== USER REGISTRATION ==============

fn register_users(engine: Subject(EngineMessage), count: Int) -> List(UserId) {
  register_users_loop(engine, count, 0, [])
}

fn register_users_loop(
  engine: Subject(EngineMessage),
  total: Int,
  current: Int,
  acc: List(UserId),
) -> List(UserId) {
  case current < total {
    False -> list.reverse(acc)
    True -> {
      let username = string.concat(["user", int.to_string(current)])
      let subject = process.new_subject()
      process.send(engine, RegisterAccount(username, subject))
      case process.receive(subject, 2000) {
        Ok(Ok(user_id)) ->
          register_users_loop(engine, total, { current + 1 }, [user_id, ..acc])
        _ -> register_users_loop(engine, total, { current + 1 }, acc)
      }
    }
  }
}

// ============== SUBREDDIT CREATION ==============

fn create_subreddits(
  engine: Subject(EngineMessage),
  creator: UserId,
  count: Int,
) -> List(SubredditId) {
  create_subreddits_loop(engine, creator, count, 0, [])
}

fn create_subreddits_loop(
  engine: Subject(EngineMessage),
  creator: UserId,
  total: Int,
  current: Int,
  acc: List(SubredditId),
) -> List(SubredditId) {
  case current < total {
    False -> list.reverse(acc)
    True -> {
      let name = string.concat(["subreddit", int.to_string(current)])
      let subject = process.new_subject()
      process.send(engine, CreateSubreddit(name, creator, subject))
      case process.receive(subject, 2000) {
        Ok(Ok(sub_id)) ->
          create_subreddits_loop(engine, creator, total, { current + 1 }, [
            sub_id,
            ..acc
          ])
        _ ->
          create_subreddits_loop(engine, creator, total, { current + 1 }, acc)
      }
    }
  }
}

// ============== ZIPF DISTRIBUTION ==============

fn generate_zipf_distribution(n: Int, s: Float, total_users: Int) -> List(Int) {
  let probabilities = calculate_zipf_probabilities(n, s, 1, [])
  normalize_to_counts(probabilities, total_users)
}

fn calculate_zipf_probabilities(
  n: Int,
  s: Float,
  current: Int,
  acc: List(Float),
) -> List(Float) {
  case current > n {
    True -> list.reverse(acc)
    False -> {
      let rank_float = int.to_float(current)
      let prob = 1.0 /. power(rank_float, s)
      calculate_zipf_probabilities(n, s, { current + 1 }, [prob, ..acc])
    }
  }
}

fn power(base: Float, exponent: Float) -> Float {
  case exponent <=. 0.0 {
    True -> 1.0
    False -> {
      base *. power(base, { exponent -. 1.0 })
    }
  }
}

fn normalize_to_counts(probs: List(Float), total: Int) -> List(Int) {
  let sum = list.fold(probs, 0.0, fn(acc, p) { acc +. p })
  let total_float = int.to_float(total)
  list.map(probs, fn(p) {
    let ratio = p /. sum
    let count = ratio *. total_float
    float.round(count)
  })
}

fn distribute_users_zipf(
  engine: Subject(EngineMessage),
  users: List(UserId),
  subreddits: List(SubredditId),
  ranks: List(Int),
) -> Nil {
  distribute_loop(engine, users, subreddits, ranks, 0)
}

fn distribute_loop(
  engine: Subject(EngineMessage),
  users: List(UserId),
  subreddits: List(SubredditId),
  ranks: List(Int),
  index: Int,
) -> Nil {
  case index < list.length(subreddits) {
    False -> Nil
    True -> {
      let sub_result = get_at_index(subreddits, index)
      let rank_result = get_at_index(ranks, index)
      case sub_result, rank_result {
        Ok(sub), Ok(count) -> {
          let selected = list.take(users, count)
          join_users_to_sub(engine, selected, sub)
          distribute_loop(engine, users, subreddits, ranks, { index + 1 })
        }
        _, _ -> distribute_loop(engine, users, subreddits, ranks, { index + 1 })
      }
    }
  }
}

fn get_at_index(items: List(a), index: Int) -> Result(a, Nil) {
  items
  |> list.drop(index)
  |> list.first
}

fn join_users_to_sub(
  engine: Subject(EngineMessage),
  users: List(UserId),
  subreddit: SubredditId,
) -> Nil {
  case users {
    [] -> Nil
    [user, ..rest] -> {
      let subject = process.new_subject()
      process.send(engine, JoinSubreddit(user, subreddit, subject))
      let _ = process.receive(subject, 2000)
      join_users_to_sub(engine, rest, subreddit)
    }
  }
}

// ============== ACTIVITY INITIALIZATION ==============

fn initialize_activities(
  users: List(UserId),
  zipf_ranks: List(Int),
) -> List(UserActivity) {
  let assert Ok(max_rank) = list.reduce(zipf_ranks, int.max)
  list.map(users, fn(user) {
    let posts = calculate_post_count(max_rank)
    UserActivity(user_id: user, posts_count: posts, is_online: True)
  })
}

fn calculate_post_count(max_members: Int) -> Int {
  let base = 5
  let bonus = max_members / 10
  { base + bonus }
}

// ============== CLIENT ACTOR SPAWNING ==============

fn spawn_client_actors(
  engine: Subject(EngineMessage),
  activities: List(UserActivity),
  subreddits: List(SubredditId),
  num_clients: Int,
) -> List(Subject(ClientMessage)) {
  let users_per_client = list.length(activities) / num_clients
  let remainder = list.length(activities) % num_clients

  spawn_clients_loop(
    engine,
    activities,
    subreddits,
    num_clients,
    users_per_client,
    remainder,
    0,
    [],
  )
}

fn spawn_clients_loop(
  engine: Subject(EngineMessage),
  activities: List(UserActivity),
  subreddits: List(SubredditId),
  total_clients: Int,
  users_per_client: Int,
  remainder: Int,
  current: Int,
  acc: List(Subject(ClientMessage)),
) -> List(Subject(ClientMessage)) {
  case current < total_clients {
    False -> list.reverse(acc)
    True -> {
      let extra = case current < remainder {
        True -> 1
        False -> 0
      }
      let take_count = users_per_client + extra
      let skip_count = current * users_per_client + int.min(current, remainder)

      let client_users =
        activities
        |> list.drop(skip_count)
        |> list.take(take_count)

      let assert Ok(client) =
        client_actor.start_client(current, engine, client_users, subreddits)

      spawn_clients_loop(
        engine,
        activities,
        subreddits,
        total_clients,
        users_per_client,
        remainder,
        { current + 1 },
        [client, ..acc],
      )
    }
  }
}

// ============== PARALLEL SIMULATION ROUNDS ==============

fn simulate_rounds_parallel(
  clients: List(Subject(ClientMessage)),
  config: SimConfig,
  round: Int,
) -> Nil {
  case round < config.simulation_rounds {
    False -> Nil
    True -> {
      case { round % 10 } == 0 {
        True ->
          io.println(
            string.concat([
              "  Round ",
              int.to_string({ round + 1 }),
              "/",
              int.to_string(config.simulation_rounds),
            ]),
          )
        False -> Nil
      }

      broadcast_connection_simulation(
        clients,
        config.connection_change_probability,
      )

      broadcast_actions(clients, config.actions_per_round, round)

      simulate_rounds_parallel(clients, config, { round + 1 })
    }
  }
}

fn broadcast_connection_simulation(
  clients: List(Subject(ClientMessage)),
  probability: Float,
) -> Nil {
  let subjects = list.map(clients, fn(_) { process.new_subject() })

  list.zip(clients, subjects)
  |> list.each(fn(pair) {
    let #(client, subject) = pair
    process.send(client, SimulateConnections(probability, subject))
  })

  list.each(subjects, fn(subject) {
    let _ = process.receive(subject, 5000)
    Nil
  })
}

fn broadcast_actions(
  clients: List(Subject(ClientMessage)),
  actions: Int,
  round: Int,
) -> Nil {
  let subjects = list.map(clients, fn(_) { process.new_subject() })

  list.zip(clients, subjects)
  |> list.each(fn(pair) {
    let #(client, subject) = pair
    // Give each client the full action count - they'll work on their assigned users
    process.send(client, PerformActions(actions, round, subject))
  })

  list.each(subjects, fn(subject) {
    let _ = process.receive(subject, 5000)
    Nil
  })
}

// ============== CLIENT METRICS COLLECTION ==============

fn collect_client_metrics(clients: List(Subject(ClientMessage))) -> Nil {
  io.println("  Aggregating metrics from all clients...")

  let all_metrics =
    list.map(clients, fn(client) {
      let subject = process.new_subject()
      process.send(client, ClientGetMetrics(subject))
      case process.receive(subject, 2000) {
        Ok(metrics) -> metrics
        Error(_) -> client_actor.ClientMetrics(0, 0, 0, 0)
      }
    })

  let total_actions =
    list.fold(all_metrics, 0, fn(acc, m) { acc + m.actions_performed })
  let total_success =
    list.fold(all_metrics, 0, fn(acc, m) { acc + m.actions_succeeded })
  let total_failed =
    list.fold(all_metrics, 0, fn(acc, m) { acc + m.actions_failed })

  io.println(
    string.concat([
      "  Total Client Actions: ",
      int.to_string(total_actions),
    ]),
  )
  io.println(
    string.concat([
      "  Client Successes: ",
      int.to_string(total_success),
    ]),
  )
  io.println(
    string.concat(["  Client Failures: ", int.to_string(total_failed)]),
  )
}

fn shutdown_clients(clients: List(Subject(ClientMessage))) -> Nil {
  list.each(clients, fn(client) { process.send(client, ClientShutdown) })
  process.sleep(100)
}

// ============== REPORTING ==============

fn print_subreddit_distribution(
  engine: Subject(EngineMessage),
  subreddits: List(SubredditId),
) -> Nil {
  io.println("  Top 5 Subreddits by Members:")
  print_top_subreddits(engine, subreddits, 0, 5)
}

fn print_top_subreddits(
  engine: Subject(EngineMessage),
  subreddits: List(SubredditId),
  index: Int,
  limit: Int,
) -> Nil {
  case index < limit {
    False -> Nil
    True -> {
      let sub_result = get_at_index(subreddits, index)
      case sub_result {
        Ok(sub_id) -> {
          let subject = process.new_subject()
          process.send(engine, GetSubredditInfo(sub_id, subject))
          case process.receive(subject, 1000) {
            Ok(Ok(sub)) -> {
              io.println(
                string.concat([
                  "    ",
                  sub.name,
                  ": ",
                  int.to_string(sub.member_count),
                  " members",
                ]),
              )
              print_top_subreddits(engine, subreddits, { index + 1 }, limit)
            }
            _ -> print_top_subreddits(engine, subreddits, { index + 1 }, limit)
          }
        }
        Error(_) -> Nil
      }
    }
  }
}

fn print_final_stats(engine: Subject(EngineMessage)) -> Nil {
  let subject = process.new_subject()
  process.send(engine, GetStats(subject))
  case process.receive(subject, 2000) {
    Ok(stats) -> {
      io.println(
        string.concat(["  Total Users: ", int.to_string(stats.total_users)]),
      )
      io.println(
        string.concat(["  Online Users: ", int.to_string(stats.online_users)]),
      )
      io.println(
        string.concat([
          "  Total Subreddits: ",
          int.to_string(stats.total_subreddits),
        ]),
      )
      io.println(
        string.concat(["  Total Posts: ", int.to_string(stats.total_posts)]),
      )
      io.println(
        string.concat([
          "  Total Comments: ",
          int.to_string(stats.total_comments),
        ]),
      )
      io.println(
        string.concat([
          "  Total Messages: ",
          int.to_string(stats.total_messages),
        ]),
      )
    }
    Error(_) -> io.println("  Failed to retrieve stats")
  }
}

fn print_performance_report(
  engine: Subject(EngineMessage),
  start_time: Int,
  end_time: Int,
) -> Nil {
  let duration = {
    end_time - start_time
  }
  io.println("\n===============================================")
  io.println("         PERFORMANCE REPORT")
  io.println("===============================================")
  io.println(
    string.concat(["Execution Time: ", int.to_string(duration), " ms"]),
  )

  let subject = process.new_subject()
  process.send(engine, GetMetrics(subject))
  case process.receive(subject, 2000) {
    Ok(metrics) -> {
      io.println(
        string.concat([
          "Total Requests: ",
          int.to_string(metrics.total_requests),
        ]),
      )
      io.println(
        string.concat([
          "Successful Operations: ",
          int.to_string(metrics.successful_operations),
        ]),
      )
      io.println(
        string.concat([
          "Failed Operations: ",
          int.to_string(metrics.failed_operations),
        ]),
      )
      io.println(
        string.concat(["Posts Created: ", int.to_string(metrics.posts_created)]),
      )
      io.println(
        string.concat([
          "Comments Created: ",
          int.to_string(metrics.comments_created),
        ]),
      )
      io.println(
        string.concat(["Messages Sent: ", int.to_string(metrics.messages_sent)]),
      )

      case metrics.total_requests > 0 {
        True -> {
          let success_rate = {
            {
              int.to_float(metrics.successful_operations)
              /. int.to_float(metrics.total_requests)
            }
            *. 100.0
          }
          io.println(
            string.concat(["Success Rate: ", float.to_string(success_rate), "%"]),
          )
        }
        False -> Nil
      }

      case duration > 0 {
        True -> {
          let throughput = {
            { int.to_float(metrics.total_requests) /. int.to_float(duration) }
            *. 1000.0
          }
          io.println(
            string.concat([
              "Throughput: ",
              float.to_string(throughput),
              " requests/second",
            ]),
          )
        }
        False -> Nil
      }
    }
    Error(_) -> io.println("Failed to retrieve metrics")
  }
  io.println("===============================================")
}

// ============== COMMAND LINE ARGUMENT PARSING ==============

fn parse_config_from_args(args: List(String)) -> SimConfig {
  case args {
    [] -> default_config()
    ["--help"] | ["-h"] -> {
      print_usage()
      default_config()
    }
    _ -> parse_args_loop(args, default_config())
  }
}

fn default_config() -> SimConfig {
  SimConfig(
    num_users: 100,
    num_subreddits: 20,
    simulation_rounds: 50,
    zipf_parameter: 1.5,
    actions_per_round: 10,
    connection_change_probability: 0.03,
    num_client_actors: 16,
  )
}

fn parse_args_loop(args: List(String), config: SimConfig) -> SimConfig {
  case args {
    [] -> config
    ["--users", value, ..rest] -> {
      let users = int.parse(value) |> result.unwrap(100)
      parse_args_loop(rest, SimConfig(..config, num_users: users))
    }
    ["--subreddits", value, ..rest] -> {
      let subs = int.parse(value) |> result.unwrap(20)
      parse_args_loop(rest, SimConfig(..config, num_subreddits: subs))
    }
    ["--rounds", value, ..rest] -> {
      let rounds = int.parse(value) |> result.unwrap(50)
      parse_args_loop(rest, SimConfig(..config, simulation_rounds: rounds))
    }
    ["--actions", value, ..rest] -> {
      let actions = int.parse(value) |> result.unwrap(10)
      parse_args_loop(rest, SimConfig(..config, actions_per_round: actions))
    }
    ["--clients", value, ..rest] -> {
      let clients = int.parse(value) |> result.unwrap(16)
      parse_args_loop(rest, SimConfig(..config, num_client_actors: clients))
    }
    ["--connection-prob", value, ..rest] -> {
      let prob = float.parse(value) |> result.unwrap(0.03)
      parse_args_loop(
        rest,
        SimConfig(..config, connection_change_probability: prob),
      )
    }
    [_, ..rest] -> parse_args_loop(rest, config)
  }
}

fn print_usage() -> Nil {
  io.println("\nUsage: gleam run -m simulator [OPTIONS]\n")
  io.println("Options:")
  io.println("  --users <N>              Number of users (default: 100)")
  io.println("  --subreddits <N>         Number of subreddits (default: 20)")
  io.println("  --rounds <N>             Simulation rounds (default: 50)")
  io.println("  --actions <N>            Actions per round (default: 10)")
  io.println("  --clients <N>            Client actors (default: 16)")
  io.println(
    "  --connection-prob <F>    Connection change probability (default: 0.03)",
  )
  io.println("  --help, -h               Show this help\n")
  io.println("Examples:")
  io.println("  gleam run -m simulator")
  io.println("  gleam run -m simulator -- --users 500 --rounds 100")
  io.println(
    "  gleam run -m simulator -- --users 1000 --clients 32 --connection-prob 0.05\n",
  )
}

@external(erlang, "erlang", "monotonic_time")
fn erlang_monotonic_time(unit: Int) -> Int

fn get_timestamp() -> Int {
  erlang_monotonic_time(1000)
}
