import gleam/erlang/process.{type Subject}
import gleam/io
import gleam/list
import gleam/otp/actor
import gleam/result  

// ============== TYPES ==============

pub type Event {
  NewPost(post_id: String, subreddit_id: String, author: String)
  NewComment(comment_id: String, post_id: String, author: String)
  UserOnline(user_id: String)
  UserOffline(user_id: String)
  NewUpvote(target_id: String, voter: String)
  NewDownvote(target_id: String, voter: String)
}

pub type Subscriber {
  Subscriber(pid: Subject(Event), user_id: String)
}

pub type BroadcasterState {
  BroadcasterState(subscribers: List(Subscriber))
}

pub type BroadcasterMessage {
  Subscribe(Subject(Event), String)
  Unsubscribe(String)
  Broadcast(Event)
  ShutdownBroadcaster
}

// ============== START BROADCASTER ==============

pub fn start_broadcaster() -> Result(Subject(BroadcasterMessage), actor.StartError) {
  let initial_state = BroadcasterState(subscribers: [])
  
  actor.new(initial_state)
  |> actor.on_message(handle_message)
  |> actor.start
  |> result.map(fn(started) { started.data })
}

// ============== MESSAGE HANDLER ==============

fn handle_message(
  state: BroadcasterState,
  message: BroadcasterMessage,
) -> actor.Next(BroadcasterState, BroadcasterMessage) {
  case message {
    Subscribe(pid, user_id) -> {
      let new_subscriber = Subscriber(pid, user_id)
      let updated_subscribers = [new_subscriber, ..state.subscribers]
      io.println("📢 Subscriber added: " <> user_id)
      actor.continue(BroadcasterState(updated_subscribers))
    }
    
    Unsubscribe(user_id) -> {
      let updated_subscribers =
        list.filter(state.subscribers, fn(sub) { sub.user_id != user_id })
      io.println("📢 Subscriber removed: " <> user_id)
      actor.continue(BroadcasterState(updated_subscribers))
    }
    
    Broadcast(event) -> {
      // Send event to all subscribers
      list.each(state.subscribers, fn(sub) {
        process.send(sub.pid, event)
      })
      
      case event {
        NewPost(_, _, _) -> io.println("📢 Broadcasting: NewPost event")
        NewComment(_, _, _) -> io.println("📢 Broadcasting: NewComment event")
        UserOnline(_) -> io.println("📢 Broadcasting: UserOnline event")
        UserOffline(_) -> io.println("📢 Broadcasting: UserOffline event")
        NewUpvote(_, _) -> io.println("📢 Broadcasting: NewUpvote event")
        NewDownvote(_, _) -> io.println("📢 Broadcasting: NewDownvote event")
      }
      
      actor.continue(state)
    }
    
    ShutdownBroadcaster -> {
      io.println("📢 Event broadcaster shutting down...")
      actor.stop()
    }
  }
}

// ============== HELPER FUNCTIONS ==============

/// Subscribe to events
pub fn subscribe(broadcaster: Subject(BroadcasterMessage), user_id: String) -> Subject(Event) {
  let event_subject = process.new_subject()
  process.send(broadcaster, Subscribe(event_subject, user_id))
  event_subject
}

/// Unsubscribe from events
pub fn unsubscribe(broadcaster: Subject(BroadcasterMessage), user_id: String) -> Nil {
  process.send(broadcaster, Unsubscribe(user_id))
}

/// Broadcast an event to all subscribers
pub fn broadcast(broadcaster: Subject(BroadcasterMessage), event: Event) -> Nil {
  process.send(broadcaster, Broadcast(event))
}

/// Shutdown broadcaster
pub fn shutdown(broadcaster: Subject(BroadcasterMessage)) -> Nil {
  process.send(broadcaster, ShutdownBroadcaster)
}
