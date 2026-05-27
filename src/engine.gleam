import gleam/dict.{type Dict}
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/io
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/result
import gleam/string

// ============== TYPES ==============

pub type UserId =
  String

pub type SubredditId =
  String

pub type PostId =
  String

pub type CommentId =
  String

pub type MessageId =
  String

pub type User {
  User(
    user_id: UserId,
    username: String,
    public_key: Option(String),
    karma: Int,
    subscriptions: List(SubredditId),
    is_online: Bool,
  )
}

pub type Subreddit {
  Subreddit(
    subreddit_id: SubredditId,
    name: String,
    creator: UserId,
    members: List(UserId),
    member_count: Int,
    created_at: Int,
  )
}

pub type Post {
  Post(
    id: PostId,
    author: UserId,
    subreddit: SubredditId,
    content: String,
    upvotes: Int,
    downvotes: Int,
    is_repost: Bool,
    signature: Option(String),
    created_at: Int,
  )
}

pub type Comment {
  Comment(
    id: CommentId,
    author: UserId,
    post_id: PostId,
    parent_id: Option(CommentId),
    content: String,
    upvotes: Int,
    downvotes: Int,
    signature: Option(String),
    created_at: Int,
  )
}

pub type DirectMessage {
  DirectMessage(
    id: MessageId,
    from: UserId,
    to: UserId,
    content: String,
    timestamp: Int,
  )
}

pub type Vote {
  Vote(voter: UserId, target: String, is_upvote: Bool)
}

pub type EngineState {
  EngineState(
    users: Dict(UserId, User),
    username_counts: Dict(String, Int),
    subreddits: Dict(SubredditId, Subreddit),
    subreddit_name_counts: Dict(String, Int),
    posts: Dict(PostId, Post),
    comments: Dict(CommentId, Comment),
    votes: List(Vote),
    direct_messages: Dict(UserId, List(DirectMessage)),
    next_user_id: Int,
    next_post_id: Int,
    next_comment_id: Int,
    next_message_id: Int,
    metrics: PerformanceMetrics,
  )
}


pub type PerformanceMetrics {
  PerformanceMetrics(
    total_requests: Int,
    successful_operations: Int,
    failed_operations: Int,
    posts_created: Int,
    comments_created: Int,
    messages_sent: Int,
  )
}

pub type EngineStats {
  EngineStats(
    total_users: Int,
    total_subreddits: Int,
    total_posts: Int,
    total_comments: Int,
    total_messages: Int,
    online_users: Int,
  )
}

pub type VoteType {
  VotePost
  VoteComment
}

// ============== MESSAGES ==============

pub type EngineMessage {
  RegisterAccount(username: String, reply: Subject(Result(UserId, String)))
  RegisterAccountWithKey(
    username: String,
    public_key: String,
    reply: Subject(Result(UserId, String)),
  )
  Login(username: String, index: Int, reply: Subject(Result(UserId, String)))
  Logout(user_id: UserId, reply: Subject(Result(Nil, String)))
  GetUserPublicKey(user_id: UserId, reply: Subject(Result(String, String)))
  CreateSubreddit(
    name: String,
    creator: UserId,
    reply: Subject(Result(SubredditId, String)),
  )
  GetSubredditInfo(
    subreddit_id: SubredditId,
    reply: Subject(Result(Subreddit, String)),
  )
  JoinSubreddit(
    user: UserId,
    subreddit: SubredditId,
    reply: Subject(Result(Nil, String)),
  )
  LeaveSubreddit(
    user: UserId,
    subreddit: SubredditId,
    reply: Subject(Result(Nil, String)),
  )
  CreatePost(
    author: UserId,
    subreddit: SubredditId,
    content: String,
    is_repost: Bool,
    signature: Option(String),
    reply: Subject(Result(PostId, String)),
  )
  CreateComment(
    author: UserId,
    post_id: PostId,
    parent_id: Option(CommentId),
    content: String,
    signature: Option(String),
    reply: Subject(Result(CommentId, String)),
  )
  Upvote(
    user: UserId,
    target_id: String,
    vote_type: VoteType,
    reply: Subject(Result(Nil, String)),
  )
  Downvote(
    user: UserId,
    target_id: String,
    vote_type: VoteType,
    reply: Subject(Result(Nil, String)),
  )
  GetFeed(user: UserId, reply: Subject(Result(List(Post), String)))
  GetKarma(user: UserId, reply: Subject(Result(Int, String)))
  SendDirectMessage(
    from: UserId,
    to: UserId,
    content: String,
    reply: Subject(Result(MessageId, String)),
  )
  GetDirectMessages(user: UserId, reply: Subject(Result(List(DirectMessage), String)))
  GetMetrics(reply: Subject(PerformanceMetrics))
  GetStats(reply: Subject(EngineStats))
  Shutdown
}

// ============== ENGINE START ==============

pub fn start_engine() -> Result(Subject(EngineMessage), actor.StartError) {
  let initial_state =
    EngineState(
      users: dict.new(),
      username_counts: dict.new(),
      subreddits: dict.new(),
      subreddit_name_counts: dict.new(),
      posts: dict.new(),
      comments: dict.new(),
      votes: [],
      direct_messages: dict.new(),
      next_user_id: 0,
      next_post_id: 0,
      next_comment_id: 0,
      next_message_id: 0,
      metrics: PerformanceMetrics(
        total_requests: 0,
        successful_operations: 0,
        failed_operations: 0,
        posts_created: 0,
        comments_created: 0,
        messages_sent: 0,
      ),
    )

  actor.new(initial_state)
  |> actor.on_message(handle_message)
  |> actor.start
  |> result.map(fn(started) { started.data })
}

// ============== MESSAGE HANDLER ==============

fn handle_message(
  state: EngineState,
  message: EngineMessage,
) -> actor.Next(EngineState, EngineMessage) {
  let new_state =
    EngineState(
      ..state,
      metrics: PerformanceMetrics(
        ..state.metrics,
        total_requests: state.metrics.total_requests + 1,
      ),
    )

  case message {
    RegisterAccount(username, reply) -> {
      let #(result, updated_state) = register_account(new_state, username, None)
      process.send(reply, result)
      actor.continue(updated_state)
    }

    RegisterAccountWithKey(username, public_key, reply) -> {
      let #(result, updated_state) =
        register_account(new_state, username, Some(public_key))
      process.send(reply, result)
      actor.continue(updated_state)
    }

        Login(username, index, reply) -> {
      // Construct user_id from username and index
      let user_id = string.concat(["user_", username, "_", int.to_string(index)])
      
      case dict.get(new_state.users, user_id) {
        Error(_) -> {
          process.send(reply, Error("User not found"))
          actor.continue(increment_failed(new_state))
        }
        Ok(user) -> {
          // Mark user as online
          let updated_user = User(..user, is_online: True)
          
          let updated_state =
            EngineState(
              ..new_state,
              users: dict.insert(new_state.users, user_id, updated_user),
              metrics: PerformanceMetrics(
                ..new_state.metrics,
                successful_operations: new_state.metrics.successful_operations + 1,
              ),
            )
          
          process.send(reply, Ok(user_id))
          actor.continue(updated_state)
        }
      }
    }

    Logout(user_id, reply) -> {
      case dict.get(new_state.users, user_id) {
        Error(_) -> {
          process.send(reply, Error("User not found"))
          actor.continue(increment_failed(new_state))
        }
        Ok(user) -> {
          // Mark user as offline
          let updated_user = User(..user, is_online: False)
          
          let updated_state =
            EngineState(
              ..new_state,
              users: dict.insert(new_state.users, user_id, updated_user),
              metrics: PerformanceMetrics(
                ..new_state.metrics,
                successful_operations: new_state.metrics.successful_operations + 1,
              ),
            )
          
          process.send(reply, Ok(Nil))
          actor.continue(updated_state)
        }
      }
    }


    GetUserPublicKey(user_id, reply) -> {
      case dict.get(state.users, user_id) {
        Ok(user) -> {
          case user.public_key {
            Some(key) -> process.send(reply, Ok(key))
            None -> process.send(reply, Error("User has no public key"))
          }
        }
        Error(_) -> process.send(reply, Error("User not found"))
      }
      actor.continue(new_state)
    }

    CreateSubreddit(name, creator, reply) -> {
      let #(result, updated_state) = create_subreddit(new_state, name, creator)
      process.send(reply, result)
      actor.continue(updated_state)
    }

    GetSubredditInfo(subreddit_id, reply) -> {
      case dict.get(state.subreddits, subreddit_id) {
        Ok(subreddit) -> process.send(reply, Ok(subreddit))
        Error(_) -> process.send(reply, Error("Subreddit not found"))
      }
      actor.continue(new_state)
    }

    JoinSubreddit(user, subreddit, reply) -> {
      let #(result, updated_state) = join_subreddit(new_state, user, subreddit)
      process.send(reply, result)
      actor.continue(updated_state)
    }

    LeaveSubreddit(user, subreddit, reply) -> {
      let #(result, updated_state) = leave_subreddit(new_state, user, subreddit)
      process.send(reply, result)
      actor.continue(updated_state)
    }

    CreatePost(author, subreddit, content, is_repost, signature, reply) -> {
      let #(result, updated_state) =
        create_post(new_state, author, subreddit, content, is_repost, signature)
      process.send(reply, result)
      actor.continue(updated_state)
    }

    CreateComment(author, post_id, parent_id, content, signature, reply) -> {
      let #(result, updated_state) =
        create_comment(new_state, author, post_id, parent_id, content, signature)
      process.send(reply, result)
      actor.continue(updated_state)
    }

    Upvote(user, target_id, vote_type, reply) -> {
      let #(result, updated_state) = handle_vote(new_state, user, target_id, True, vote_type)
      process.send(reply, result)
      actor.continue(updated_state)
    }

    Downvote(user, target_id, vote_type, reply) -> {
      let #(result, updated_state) = handle_vote(new_state, user, target_id, False, vote_type)
      process.send(reply, result)
      actor.continue(updated_state)
    }

    GetFeed(user, reply) -> {
      let result = get_user_feed(state, user)
      process.send(reply, result)
      actor.continue(new_state)
    }

    GetKarma(user, reply) -> {
      let result = calculate_karma(state, user)
      process.send(reply, result)
      actor.continue(new_state)
    }

    SendDirectMessage(from, to, content, reply) -> {
      let #(result, updated_state) = send_direct_message(new_state, from, to, content)
      process.send(reply, result)
      actor.continue(updated_state)
    }

    GetDirectMessages(user, reply) -> {
      let result = get_direct_messages(state, user)
      process.send(reply, result)
      actor.continue(new_state)
    }

    GetMetrics(reply) -> {
      process.send(reply, state.metrics)
      actor.continue(new_state)
    }

    GetStats(reply) -> {
      // ✅ COUNT ONLINE USERS FROM ENGINE STATE
      let online_count = count_online_users(state.users)
      
      let stats =
        EngineStats(
          total_users: dict.size(state.users),
          total_subreddits: dict.size(state.subreddits),
          total_posts: dict.size(state.posts),
          total_comments: dict.size(state.comments),
          total_messages: dict.fold(state.direct_messages, 0, fn(acc, _, msgs) {
            acc + list.length(msgs)
          }),
          online_users: online_count,  // ✅ USE COMPUTED VALUE
        )
      process.send(reply, stats)
      actor.continue(new_state)
    }

    Shutdown -> {
      io.println("Engine shutting down...")
      actor.stop()
    }
  }
}

// ============== REGISTER ACCOUNT ==============

fn register_account(
  state: EngineState,
  username: String,
  public_key: Option(String),
) -> #(Result(UserId, String), EngineState) {
  let count = case dict.get(state.username_counts, username) {
    Ok(n) -> n
    Error(_) -> 0
  }

  let user_id =
    string.concat(["user_", username, "_", int.to_string(count)])

  let new_user =
    User(
      user_id: user_id,
      username: username,
      public_key: public_key,
      karma: 0,
      subscriptions: [],
      is_online: False,
    )

  let new_state =
    EngineState(
      ..state,
      users: dict.insert(state.users, user_id, new_user),
      username_counts: dict.insert(state.username_counts, username, count + 1),
      next_user_id: state.next_user_id + 1,
      metrics: PerformanceMetrics(
        ..state.metrics,
        successful_operations: state.metrics.successful_operations + 1,
      ),
    )

  #(Ok(user_id), new_state)
}

// ============== CREATE SUBREDDIT ==============

// ============== CREATE SUBREDDIT ==============

fn create_subreddit(
  state: EngineState,
  name: String,
  creator: UserId,
) -> #(Result(SubredditId, String), EngineState) {
  case dict.get(state.users, creator) {
    Error(_) -> #(Error("User not found"), increment_failed(state))
    Ok(creator_user) -> {
      // ✅ FIX: Get count for THIS subreddit name
      let count = case dict.get(state.subreddit_name_counts, name) {
        Ok(n) -> n
        Error(_) -> 0
      }
      
      // ✅ FIX: Use per-name count
      let subreddit_id =
        string.concat(["sub_", name, "_", int.to_string(count)])
      
      let now = get_timestamp()
      
      let new_subreddit =
        Subreddit(
          subreddit_id: subreddit_id,
          name: name,
          creator: creator,
          members: [creator],
          member_count: 1,
          created_at: now,
        )
      
      // ✅ FIX: Auto-subscribe creator
      let updated_creator =
        User(..creator_user, subscriptions: [subreddit_id, ..creator_user.subscriptions])
      
      let new_state =
        EngineState(
          ..state,
          subreddits: dict.insert(state.subreddits, subreddit_id, new_subreddit),
          users: dict.insert(state.users, creator, updated_creator),
          subreddit_name_counts: dict.insert(state.subreddit_name_counts, name, count + 1),  // ✅ ADD
          metrics: PerformanceMetrics(
            ..state.metrics,
            successful_operations: state.metrics.successful_operations + 1,
          ),
        )
      
      #(Ok(subreddit_id), new_state)
    }
  }
}



// ============== JOIN SUBREDDIT ==============

fn join_subreddit(
  state: EngineState,
  user: UserId,
  subreddit: SubredditId,
) -> #(Result(Nil, String), EngineState) {
  case dict.get(state.users, user), dict.get(state.subreddits, subreddit) {
    Error(_), _ -> #(Error("User not found"), increment_failed(state))
    _, Error(_) -> #(Error("Subreddit not found"), increment_failed(state))
    Ok(user_data), Ok(sub) -> {
      case list.contains(sub.members, user) {
        True -> #(Ok(Nil), state)
        False -> {
          let updated_sub =
            Subreddit(
              ..sub,
              members: [user, ..sub.members],
              member_count: sub.member_count + 1,
            )

          let updated_user =
            User(..user_data, subscriptions: [subreddit, ..user_data.subscriptions])

          let new_state =
            EngineState(
              ..state,
              subreddits: dict.insert(state.subreddits, subreddit, updated_sub),
              users: dict.insert(state.users, user, updated_user),
              metrics: PerformanceMetrics(
                ..state.metrics,
                successful_operations: state.metrics.successful_operations + 1,
              ),
            )

          #(Ok(Nil), new_state)
        }
      }
    }
  }
}

// ============== LEAVE SUBREDDIT ==============

fn leave_subreddit(
  state: EngineState,
  user: UserId,
  subreddit: SubredditId,
) -> #(Result(Nil, String), EngineState) {
  case dict.get(state.users, user), dict.get(state.subreddits, subreddit) {
    Error(_), _ -> #(Error("User not found"), increment_failed(state))
    _, Error(_) -> #(Error("Subreddit not found"), increment_failed(state))
    Ok(user_data), Ok(sub) -> {
      let updated_sub =
        Subreddit(
          ..sub,
          members: list.filter(sub.members, fn(m) { m != user }),
          member_count: int.max(0, sub.member_count - 1),
        )

      let updated_user =
        User(
          ..user_data,
          subscriptions: list.filter(user_data.subscriptions, fn(s) {
            s != subreddit
          }),
        )

      let new_state =
        EngineState(
          ..state,
          subreddits: dict.insert(state.subreddits, subreddit, updated_sub),
          users: dict.insert(state.users, user, updated_user),
          metrics: PerformanceMetrics(
            ..state.metrics,
            successful_operations: state.metrics.successful_operations + 1,
          ),
        )

      #(Ok(Nil), new_state)
    }
  }
}

// ============== CREATE POST ==============

fn create_post(
  state: EngineState,
  author: UserId,
  subreddit: SubredditId,
  content: String,
  is_repost: Bool,
  signature: Option(String),
) -> #(Result(PostId, String), EngineState) {
  case dict.get(state.users, author), dict.get(state.subreddits, subreddit) {
    Error(_), _ -> #(Error("User not found"), increment_failed(state))
    _, Error(_) -> #(Error("Subreddit not found"), increment_failed(state))
    Ok(_user), Ok(sub) -> {
      case list.contains(sub.members, author) {
        False -> #(Error("User not member of subreddit"), increment_failed(state))
        True -> {
          let post_id =
            string.concat([
              "post_",
              int.to_string(state.next_post_id),
            ])

          let now = get_timestamp()

          let new_post =
            Post(
              id: post_id,
              author: author,
              subreddit: subreddit,
              content: content,
              upvotes: 0,
              downvotes: 0,
              is_repost: is_repost,
              signature: signature,
              created_at: now,
            )

          let new_state =
            EngineState(
              ..state,
              posts: dict.insert(state.posts, post_id, new_post),
              next_post_id: state.next_post_id + 1,
              metrics: PerformanceMetrics(
                ..state.metrics,
                successful_operations: state.metrics.successful_operations + 1,
                posts_created: state.metrics.posts_created + 1,
              ),
            )

          #(Ok(post_id), new_state)
        }
      }
    }
  }
}

// ============== CREATE COMMENT ==============

fn create_comment(
  state: EngineState,
  author: UserId,
  post_id: PostId,
  parent_id: Option(CommentId),
  content: String,
  signature: Option(String),
) -> #(Result(CommentId, String), EngineState) {
  case dict.get(state.users, author), dict.get(state.posts, post_id) {
    Error(_), _ -> #(Error("User not found"), increment_failed(state))
    _, Error(_) -> #(Error("Post not found"), increment_failed(state))
    Ok(_user), Ok(_post) -> {
      case parent_id {
        Some(pid) -> {
          case dict.get(state.comments, pid) {
            Error(_) -> #(Error("Parent comment not found"), increment_failed(state))
            Ok(_) -> create_comment_internal(state, author, post_id, parent_id, content, signature)
          }
        }
        None -> create_comment_internal(state, author, post_id, parent_id, content, signature)
      }
    }
  }
}

fn create_comment_internal(
  state: EngineState,
  author: UserId,
  post_id: PostId,
  parent_id: Option(CommentId),
  content: String,
  signature: Option(String),
) -> #(Result(CommentId, String), EngineState) {
  let comment_id =
    string.concat([
      "comment_",
      int.to_string(state.next_comment_id),
    ])

  let now = get_timestamp()

  let new_comment =
    Comment(
      id: comment_id,
      author: author,
      post_id: post_id,
      parent_id: parent_id,
      content: content,
      upvotes: 0,
      downvotes: 0,
      signature: signature,
      created_at: now,
    )

  let new_state =
    EngineState(
      ..state,
      comments: dict.insert(state.comments, comment_id, new_comment),
      next_comment_id: state.next_comment_id + 1,
      metrics: PerformanceMetrics(
        ..state.metrics,
        successful_operations: state.metrics.successful_operations + 1,
        comments_created: state.metrics.comments_created + 1,
      ),
    )

  #(Ok(comment_id), new_state)
}

// ============== VOTING ==============

// VOTING

fn handle_vote(
  state: EngineState,
  user: UserId,
  target_id: String,
  is_upvote: Bool,
  vote_type: VoteType,
) -> #(Result(Nil, String), EngineState) {
  // 1) Check that voter exists
  case dict.get(state.users, user) {
    Error(_) -> {
      #(Error("User not found"), increment_failed(state))
    }
    Ok(_) -> {
      // 2) Ensure target exists depending on vote_type
      let target_check_result =
        case vote_type {
          VotePost ->
            case dict.get(state.posts, target_id) {
              Ok(_) -> Ok(Nil)
              Error(_) -> Error("Post not found")
            }
          VoteComment ->
            case dict.get(state.comments, target_id) {
              Ok(_) -> Ok(Nil)
              Error(_) -> Error("Comment not found")
            }
        }

      case target_check_result {
        Error(msg) ->
          #(Error(msg), increment_failed(state))

        Ok(_) -> {
          // 3) Apply / update vote in the votes list
          let existing_vote =
            list.find(state.votes, fn(v) { v.voter == user && v.target == target_id })

          let new_votes =
            case existing_vote {
              Ok(_) ->
                // Update existing vote's direction
                list.map(state.votes, fn(v) {
                  case v.voter == user && v.target == target_id {
                    True -> Vote(..v, is_upvote: is_upvote)
                    False -> v
                  }
                })
              Error(_) ->
                // First time voting on this target
                [Vote(voter: user, target: target_id, is_upvote: is_upvote), ..state.votes]
            }

          // 4) Recalculate counts for the target
          let updated_state =
            case vote_type {
              VotePost -> update_post_votes(state, target_id, new_votes)
              VoteComment -> update_comment_votes(state, target_id, new_votes)
            }

          // 5) Store updated votes + success metric
          let final_state =
            EngineState(
              ..updated_state,
              votes: new_votes,
              metrics: PerformanceMetrics(
                ..updated_state.metrics,
                successful_operations: updated_state.metrics.successful_operations + 1,
              ),
            )

          #(Ok(Nil), final_state)
        }
      }
    }
  }
}



fn update_post_votes(
  state: EngineState,
  post_id: PostId,
  votes: List(Vote),
) -> EngineState {
  case dict.get(state.posts, post_id) {
    Error(_) -> state
    Ok(post) -> {
      let post_votes = list.filter(votes, fn(v) { v.target == post_id })
      let upvotes = list.count(post_votes, fn(v) { v.is_upvote })
      let downvotes = list.count(post_votes, fn(v) { !v.is_upvote })

      let updated_post =
        Post(..post, upvotes: upvotes, downvotes: downvotes)

      EngineState(
        ..state,
        posts: dict.insert(state.posts, post_id, updated_post),
      )
    }
  }
}


fn update_comment_votes(
  state: EngineState,
  comment_id: CommentId,
  votes: List(Vote),
) -> EngineState {
  case dict.get(state.comments, comment_id) {
    Error(_) -> state
    Ok(comment) -> {
      let comment_votes = list.filter(votes, fn(v) { v.target == comment_id })
      let upvotes = list.count(comment_votes, fn(v) { v.is_upvote })
      let downvotes = list.count(comment_votes, fn(v) { !v.is_upvote })

      let updated_comment =
        Comment(..comment, upvotes: upvotes, downvotes: downvotes)

      EngineState(
        ..state,
        comments: dict.insert(state.comments, comment_id, updated_comment),
      )
    }
  }
}




// ============== GET FEED ==============

fn get_user_feed(
  state: EngineState,
  user: UserId,
) -> Result(List(Post), String) {
  case dict.get(state.users, user) {
    Error(_) -> Error("User not found")
    Ok(user_data) -> {
      let posts =
        dict.values(state.posts)
        |> list.filter(fn(post) {
          list.contains(user_data.subscriptions, post.subreddit)
        })
        |> list.sort(fn(a, b) { int.compare(b.created_at, a.created_at) })

      Ok(posts)
    }
  }
}

// ============== CALCULATE KARMA ==============

fn calculate_karma(state: EngineState, user: UserId) -> Result(Int, String) {
  case dict.get(state.users, user) {
    Error(_) -> Error("User not found")
    Ok(_) -> {
      let user_posts =
        dict.values(state.posts)
        |> list.filter(fn(p) { p.author == user })

      let user_comments =
        dict.values(state.comments)
        |> list.filter(fn(c) { c.author == user })

      let post_karma =
        list.fold(user_posts, 0, fn(acc, post) {
          acc + post.upvotes - post.downvotes
        })

      let comment_karma =
        list.fold(user_comments, 0, fn(acc, comment) {
          acc + comment.upvotes - comment.downvotes
        })

      Ok(post_karma + comment_karma)
    }
  }
}

// ============== DIRECT MESSAGES ==============

fn send_direct_message(
  state: EngineState,
  from: UserId,
  to: UserId,
  content: String,
) -> #(Result(MessageId, String), EngineState) {
  case dict.get(state.users, from), dict.get(state.users, to) {
    Error(_), _ -> #(Error("Sender not found"), increment_failed(state))
    _, Error(_) -> #(Error("Recipient not found"), increment_failed(state))
    Ok(_), Ok(_) -> {
      let message_id =
        string.concat([
          "msg_",
          int.to_string(state.next_message_id),
        ])

      let now = get_timestamp()

      let new_message =
        DirectMessage(
          id: message_id,
          from: from,
          to: to,
          content: content,
          timestamp: now,
        )

      let existing_messages = case dict.get(state.direct_messages, to) {
        Ok(msgs) -> msgs
        Error(_) -> []
      }

      let new_state =
        EngineState(
          ..state,
          direct_messages: dict.insert(
            state.direct_messages,
            to,
            [new_message, ..existing_messages],
          ),
          next_message_id: state.next_message_id + 1,
          metrics: PerformanceMetrics(
            ..state.metrics,
            successful_operations: state.metrics.successful_operations + 1,
            messages_sent: state.metrics.messages_sent + 1,
          ),
        )

      #(Ok(message_id), new_state)
    }
  }
}

fn get_direct_messages(
  state: EngineState,
  user: UserId,
) -> Result(List(DirectMessage), String) {
  case dict.get(state.users, user) {
    Error(_) -> Error("User not found")
    Ok(_) -> {
      let messages = case dict.get(state.direct_messages, user) {
        Ok(msgs) -> msgs
        Error(_) -> []
      }
      Ok(list.reverse(messages))
    }
  }
}

// ============== HELPERS ==============

fn increment_failed(state: EngineState) -> EngineState {
  EngineState(
    ..state,
    metrics: PerformanceMetrics(
      ..state.metrics,
      failed_operations: state.metrics.failed_operations + 1,
    ),
  )
}

fn count_online_users(users: Dict(UserId, User)) -> Int {
  dict.fold(users, 0, fn(acc, _key, user) {
    case user.is_online {
      True -> acc + 1
      False -> acc
    }
  })
}

@external(erlang, "erlang", "system_time")
fn erlang_system_time(unit: Int) -> Int

fn get_timestamp() -> Int {
  erlang_system_time(1000)
}
