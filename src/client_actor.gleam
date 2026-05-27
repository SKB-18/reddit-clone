import engine.{
  type EngineMessage, type SubredditId, type UserId, CreateComment, CreatePost,
  Downvote, GetFeed, SendDirectMessage, Upvote, VotePost,
}
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/io
import gleam/list
import gleam/option.{None}
import gleam/otp/actor
import gleam/result
import gleam/string

// ============== CLIENT ACTOR STATE ==============

pub type ClientState {
  ClientState(
    client_id: Int,
    engine: Subject(EngineMessage),
    assigned_users: List(UserActivity),
    subreddits: List(SubredditId),
    created_posts: List(String),
    actions_performed: Int,
    actions_succeeded: Int,
    actions_failed: Int,
  )
}

pub type UserActivity {
  UserActivity(user_id: UserId, posts_count: Int, is_online: Bool)
}

// ============== CLIENT MESSAGES ==============

pub type ClientMessage {
  SimulateConnections(probability: Float, reply: Subject(Nil))
  PerformActions(actions: Int, round: Int, reply: Subject(Nil))
  GetMetrics(reply: Subject(ClientMetrics))
  Shutdown
}

pub type ClientMetrics {
  ClientMetrics(
    client_id: Int,
    actions_performed: Int,
    actions_succeeded: Int,
    actions_failed: Int,
  )
}

// ============== CLIENT ACTOR START ==============

pub fn start_client(
  client_id: Int,
  engine: Subject(EngineMessage),
  users: List(UserActivity),
  subreddits: List(SubredditId),
) -> Result(Subject(ClientMessage), actor.StartError) {
  let initial_state =
    ClientState(
      client_id: client_id,
      engine: engine,
      assigned_users: users,
      subreddits: subreddits,
      created_posts: [],
      actions_performed: 0,
      actions_succeeded: 0,
      actions_failed: 0,
    )

  actor.new(initial_state)
  |> actor.on_message(handle_client_message)
  |> actor.start
  |> result.map(fn(started) { started.data })
}

// ============== MESSAGE HANDLER ==============

fn handle_client_message(
  state: ClientState,
  message: ClientMessage,
) -> actor.Next(ClientState, ClientMessage) {
  case message {
    SimulateConnections(probability, reply) -> {
      let updated_users = simulate_connections(state, probability)
      let new_state = ClientState(..state, assigned_users: updated_users)
      process.send(reply, Nil)
      actor.continue(new_state)
    }

    PerformActions(actions, round, reply) -> {
      let result = perform_user_actions(state, actions, round)
      process.send(reply, Nil)
      actor.continue(result)
    }

    GetMetrics(reply) -> {
      let metrics =
        ClientMetrics(
          client_id: state.client_id,
          actions_performed: state.actions_performed,
          actions_succeeded: state.actions_succeeded,
          actions_failed: state.actions_failed,
        )
      process.send(reply, metrics)
      actor.continue(state)
    }

    Shutdown -> {
      io.println(
        string.concat([
          "  Client ",
          int.to_string(state.client_id),
          " shutting down",
        ]),
      )
      actor.stop()
    }
  }
}

// ============== CONNECTION SIMULATION ==============

fn simulate_connections(
  state: ClientState,
  probability: Float,
) -> List(UserActivity) {
  // ✅ FIX: Remove SetUserOnline call - online status managed by session manager
  list.map(state.assigned_users, fn(activity) {
    let should_change = should_toggle_connection(probability)
    case should_change {
      True -> {
        let new_status = bool_not(activity.is_online)
        // Just update local state, don't call engine
        UserActivity(..activity, is_online: new_status)
      }
      False -> activity
    }
  })
}

fn should_toggle_connection(probability: Float) -> Bool {
  let random_val = random_float()
  random_val <. probability
}

fn bool_not(value: Bool) -> Bool {
  case value {
    True -> False
    False -> True
  }
}

// ============== USER ACTIONS ==============

fn perform_user_actions(
  state: ClientState,
  actions: Int,
  round: Int,
) -> ClientState {
  perform_actions_loop(state, actions, round, 0)
}

fn perform_actions_loop(
  state: ClientState,
  total: Int,
  round: Int,
  current: Int,
) -> ClientState {
  case current < total {
    False -> state
    True -> {
      let user_idx = {
        current % list.length(state.assigned_users)
      }
      let activity_result = get_at_index(state.assigned_users, user_idx)
      case activity_result {
        Ok(activity) -> {
          case activity.is_online {
            True -> {
              let #(success, updated_state) =
                execute_action(state, activity, current, round)
              let new_state = case success {
                True ->
                  ClientState(
                    ..updated_state,
                    actions_performed: { updated_state.actions_performed + 1 },
                    actions_succeeded: { updated_state.actions_succeeded + 1 },
                  )
                False ->
                  ClientState(
                    ..updated_state,
                    actions_performed: { updated_state.actions_performed + 1 },
                    actions_failed: { updated_state.actions_failed + 1 },
                  )
              }
              perform_actions_loop(new_state, total, round, { current + 1 })
            }
            False -> perform_actions_loop(state, total, round, { current + 1 })
          }
        }
        Error(_) -> perform_actions_loop(state, total, round, { current + 1 })
      }
    }
  }
}

fn execute_action(
  state: ClientState,
  activity: UserActivity,
  action_idx: Int,
  round: Int,
) -> #(Bool, ClientState) {
  let action_type = {
    action_idx % 5
  }
  case action_type {
    0 -> create_post_action(state, activity, round)
    1 -> #(create_comment_action(state, activity.user_id, round), state)
    2 -> #(perform_vote_action(state, activity.user_id, action_idx), state)
    3 -> #(send_message_action(state, activity.user_id), state)
    _ -> #(get_feed_action(state, activity.user_id), state)
  }
}

fn create_post_action(
  state: ClientState,
  activity: UserActivity,
  round: Int,
) -> #(Bool, ClientState) {
  case state.subreddits != [] {
    True -> {
      let sub_idx = {
        round % list.length(state.subreddits)
      }
      let sub_result = get_at_index(state.subreddits, sub_idx)
      case sub_result {
        Ok(sub) -> {
          let content =
            string.concat([
              "Post by ",
              activity.user_id,
              " at round ",
              int.to_string(round),
            ])
          let is_repost = { round % 7 } == 0
          let subject = process.new_subject()
          process.send(
            state.engine,
            CreatePost(activity.user_id, sub, content, is_repost, None, subject),
          )
          case process.receive(subject, 1000) {
            Ok(Ok(post_id)) -> {
              let new_state =
                ClientState(..state, created_posts: [
                  post_id,
                  ..state.created_posts
                ])
              #(True, new_state)
            }
            _ -> #(False, state)
          }
        }
        Error(_) -> #(False, state)
      }
    }
    False -> #(False, state)
  }
}

fn create_comment_action(state: ClientState, user: UserId, round: Int) -> Bool {
  let post_id = case state.created_posts != [] {
    True -> {
      let post_idx = {
        round % list.length(state.created_posts)
      }
      case get_at_index(state.created_posts, post_idx) {
        Ok(id) -> id
        Error(_) ->
          string.concat(["post_", int.to_string({ 1 + { round % 10 } })])
      }
    }
    False -> string.concat(["post_", int.to_string({ 1 + { round % 10 } })])
  }

  let content = string.concat(["Comment by ", user])
  let subject = process.new_subject()
  
  // ✅ FIX: Add None for signature parameter (6th argument)
  process.send(
    state.engine,
    CreateComment(user, post_id, None, content, None, subject),
  )
  
  case process.receive(subject, 1000) {
    Ok(Ok(_)) -> True
    _ -> False
  }
}

fn perform_vote_action(state: ClientState, user: UserId, idx: Int) -> Bool {
  let target_id = string.concat(["post_", int.to_string({ 1 + { idx % 20 } })])
  let subject = process.new_subject()
  case { idx % 2 } == 0 {
    True ->
      process.send(state.engine, Upvote(user, target_id, VotePost, subject))
    False ->
      process.send(state.engine, Downvote(user, target_id, VotePost, subject))
  }
  case process.receive(subject, 1000) {
    Ok(Ok(_)) -> True
    _ -> False
  }
}

fn send_message_action(state: ClientState, from: UserId) -> Bool {
  case list.length(state.assigned_users) > 1 {
    True -> {
      let recipient_idx =
        { string.length(from) + 1 } % list.length(state.assigned_users)
      case get_at_index(state.assigned_users, recipient_idx) {
        Ok(activity) -> {
          let to = activity.user_id
          let final_to = case to == from {
            True -> {
              case get_at_index(state.assigned_users, 0) {
                Ok(first) -> first.user_id
                Error(_) -> to
              }
            }
            False -> to
          }

          let content = string.concat(["Message from ", from])
          let subject = process.new_subject()
          process.send(
            state.engine,
            SendDirectMessage(from, final_to, content, subject),
          )
          case process.receive(subject, 1000) {
            Ok(Ok(_)) -> True
            _ -> False
          }
        }
        Error(_) -> False
      }
    }
    False -> False
  }
}

fn get_feed_action(state: ClientState, user: UserId) -> Bool {
  let subject = process.new_subject()
  process.send(state.engine, GetFeed(user, subject))
  case process.receive(subject, 1000) {
    Ok(Ok(_)) -> True  // ✅ FIX: GetFeed returns Result, unwrap it
    _ -> False
  }
}

// ============== HELPERS ==============

fn get_at_index(items: List(a), index: Int) -> Result(a, Nil) {
  items
  |> list.drop(index)
  |> list.first
}

@external(erlang, "rand", "uniform")
fn erlang_random_float() -> Float

fn random_float() -> Float {
  erlang_random_float()
}
