import gleam/bit_array
import gleam/crypto
import gleam/dict.{type Dict}
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/io
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/result
import gleam/string

// ============== TYPES ==============

pub type SessionId =
  String

pub type Session {
  Session(
    session_id: SessionId,
    user_id: String,
    username: String,
    created_at: Int,
    last_activity: Int,  // ← ADD THIS for activity tracking
    expires_at: Int,
    is_active: Bool,  // ← ADD THIS for online/offline status
  )
}

pub type SessionState {
  SessionState(sessions: Dict(SessionId, Session), next_session_id: Int)
}

pub type SessionMessage {
  CreateSession(user_id: String, username: String, reply: Subject(SessionId))
  ValidateSession(session_id: SessionId, reply: Subject(Option(Session)))
  GetUserFromSession(session_id: SessionId, reply: Subject(Option(String)))
  DeleteSession(session_id: SessionId, reply: Subject(Nil))
  UpdateActivity(session_id: SessionId, reply: Subject(Bool))  // ← NEW
  GetOnlineCount(reply: Subject(Int))  // ← NEW
  CleanupExpired(reply: Subject(Int))
  ShutdownSessions
}

// ============== SESSION MANAGER ACTOR ==============

pub fn start_session_manager() -> Result(
  Subject(SessionMessage),
  actor.StartError,
) {
  let initial_state = SessionState(sessions: dict.new(), next_session_id: 1)

  actor.new(initial_state)
  |> actor.on_message(handle_session_message)
  |> actor.start
  |> result.map(fn(started) { started.data })
}

fn handle_session_message(
  state: SessionState,
  message: SessionMessage,
) -> actor.Next(SessionState, SessionMessage) {
  case message {
    CreateSession(user_id, username, reply) -> {
      let session_id = generate_session_id(state.next_session_id)
      let now = get_timestamp()
      let expires = now + { 24 * 60 * 60 * 1000 }  // 24 hours
      
      let session =
        Session(
          session_id: session_id,
          user_id: user_id,
          username: username,
          created_at: now,
          last_activity: now,  // ← Initialize activity time
          expires_at: expires,
          is_active: True,  // ← User is online when session created
        )
      
      let new_sessions = dict.insert(state.sessions, session_id, session)
      let new_state =
        SessionState(
          sessions: new_sessions,
          next_session_id: state.next_session_id + 1,
        )
      
      process.send(reply, session_id)
      io.println("✓ Session created: " <> session_id <> " for user: " <> username)
      actor.continue(new_state)
    }

ValidateSession(session_id, reply) -> {
  case dict.get(state.sessions, session_id) {
    Ok(session) -> {
      let now = get_timestamp()
      let session_age = now - session.created_at
      let inactive_time = now - session.last_activity
      
      // ✅ Session must be active AND not expired
      case session.is_active && session_age < { 24 * 60 * 60 * 1000 } && inactive_time < { 60 * 60 * 1000 } {
        True -> {
          process.send(reply, Some(session))
          actor.continue(state)
        }
        False -> {
          // Session expired or logged out
          let new_sessions = dict.delete(state.sessions, session_id)
          let new_state = SessionState(..state, sessions: new_sessions)
          process.send(reply, None)
          io.println("⚠️  Session expired or logged out: " <> session_id)
          actor.continue(new_state)
        }
      }
    }
    Error(_) -> {
      process.send(reply, None)
      actor.continue(state)
    }
  }
}


    GetUserFromSession(session_id, reply) -> {
  case dict.get(state.sessions, session_id) {
    Ok(session) -> {
      let now = get_timestamp()
      let session_age = now - session.created_at
      let inactive_time = now - session.last_activity
      
      // ✅ CHECK: Session must be active AND not expired
      case session.is_active && session_age < { 24 * 60 * 60 * 1000 } && inactive_time < { 60 * 60 * 1000 } {
        True -> {
          process.send(reply, Some(session.user_id))
          actor.continue(state)
        }
        False -> {
          process.send(reply, None)
          actor.continue(state)
        }
      }
    }
    Error(_) -> {
      process.send(reply, None)
      actor.continue(state)
    }
  }
}


    DeleteSession(session_id, reply) -> {
      // Mark session as inactive instead of deleting
      case dict.get(state.sessions, session_id) {
        Ok(session) -> {
          let updated_session = Session(..session, is_active: False)
          let new_sessions = dict.insert(state.sessions, session_id, updated_session)
          let new_state = SessionState(..state, sessions: new_sessions)
          process.send(reply, Nil)
          io.println("✓ User logged out: " <> session.username)
          actor.continue(new_state)
        }
        Error(_) -> {
          process.send(reply, Nil)
          actor.continue(state)
        }
      }
    }

    // ✅ NEW: Update last activity time
    UpdateActivity(session_id, reply) -> {
      case dict.get(state.sessions, session_id) {
        Ok(session) -> {
          let now = get_timestamp()
          let updated_session = Session(..session, last_activity: now)
          let new_sessions = dict.insert(state.sessions, session_id, updated_session)
          let new_state = SessionState(..state, sessions: new_sessions)
          process.send(reply, True)
          actor.continue(new_state)
        }
        Error(_) -> {
          process.send(reply, False)
          actor.continue(state)
        }
      }
    }

    // ✅ NEW: Get count of online users
    GetOnlineCount(reply) -> {
      let online_count =
        state.sessions
        |> dict.values
        |> list_filter(fn(session) { session.is_active })
        |> list_length
      
      process.send(reply, online_count)
      actor.continue(state)
    }

    CleanupExpired(reply) -> {
      let now = get_timestamp()
      let new_sessions =
        dict.filter(state.sessions, fn(_id, session) {
          let session_age = now - session.created_at
          let inactive_time = now - session.last_activity
          session_age < { 24 * 60 * 60 * 1000 } && inactive_time < { 60 * 60 * 1000 }
        })
      
      let removed = dict.size(state.sessions) - dict.size(new_sessions)
      let new_state = SessionState(..state, sessions: new_sessions)
      
      case removed > 0 {
        True -> io.println("🧹 Cleaned up " <> int.to_string(removed) <> " expired sessions")
        False -> Nil
      }
      
      process.send(reply, removed)
      actor.continue(new_state)
    }

    ShutdownSessions -> {
      io.println("Session manager shutting down...")
      actor.stop()
    }
  }
}

// ============== HELPERS ==============

fn generate_session_id(id: Int) -> SessionId {
  string.concat(["session_", int.to_string(id), "_", random_suffix()])
}

fn random_suffix() -> String {
  let random_bytes = crypto.strong_random_bytes(8)
  bit_array.base64_encode(random_bytes, False)
  |> string.replace("/", "-")
  |> string.replace("+", "_")
  |> string.replace("=", "")
  |> string.slice(0, 8)
}

@external(erlang, "erlang", "system_time")
fn erlang_system_time(unit: Int) -> Int

fn get_timestamp() -> Int {
  erlang_system_time(1000)
}

// ✅ Helper functions for list operations (if not imported)
fn list_filter(list: List(a), predicate: fn(a) -> Bool) -> List(a) {
  case list {
    [] -> []
    [head, ..tail] -> {
      case predicate(head) {
        True -> [head, ..list_filter(tail, predicate)]
        False -> list_filter(tail, predicate)
      }
    }
  }
}

fn list_length(list: List(a)) -> Int {
  case list {
    [] -> 0
    [_, ..tail] -> 1 + list_length(tail)
  }
}
