import crypto_manager
import engine.{
  CreateComment, CreatePost, CreateSubreddit, Downvote, GetDirectMessages,
  GetFeed, GetKarma, GetStats, GetSubredditInfo, GetUserPublicKey, JoinSubreddit,
  LeaveSubreddit, Login, Logout, RegisterAccountWithKey, SendDirectMessage,
  Upvote, VoteComment, VotePost,
}
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/http.{Get, Post}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleam/string_tree
import session_manager.{type SessionMessage}
import wisp.{type Request, type Response}

// ============== API CONTEXT ==============

pub type ApiContext {
  ApiContext(
    engine: Subject(engine.EngineMessage),
    sessions: Subject(SessionMessage),
  )
}

// ============== MAIN REQUEST HANDLER ==============

pub fn handle_request(req: Request, ctx: ApiContext) -> Response {
  case wisp.path_segments(req) {
    // ============== PUBLIC ENDPOINTS ==============
    ["api", "register"] -> handle_register(req, ctx)
    ["api", "login"] -> handle_login(req, ctx)
    ["api", "stats"] -> handle_stats(req, ctx)
    ["api", "online"] -> handle_online_users_public(req, ctx)

    // ✅ NEW: Support index parameter for duplicate usernames
    ["api", "user", username, index_str, "about.json"] ->
      handle_user_public_key_with_index(req, ctx, username, index_str)

    // ✅ KEEP OLD ROUTE for backward compatibility (defaults to index 0)
    ["api", "user", username, "about.json"] ->
      handle_user_public_key(req, ctx, username)

    // ============== AUTHENTICATED ENDPOINTS ==============
    ["api", "me"] -> require_auth(req, ctx, handle_me)
    ["api", "logout"] -> require_auth(req, ctx, handle_logout)

    // ============== SUBREDDIT ENDPOINTS ==============
    ["api", "subreddits", "create"] ->
      require_auth(req, ctx, handle_create_subreddit)
    ["api", "subreddits", name] -> handle_get_subreddit(req, ctx, name)
    ["api", "subscribe"] -> require_auth(req, ctx, handle_subscribe)
    ["api", "unsubscribe"] -> require_auth(req, ctx, handle_unsubscribe)

    // ============== POST ENDPOINTS ==============
    ["api", "submit"] -> require_auth(req, ctx, handle_submit_post)
    ["api", "comments", "create"] ->
      require_auth(req, ctx, handle_create_comment)

    // ============== VOTING ENDPOINTS ==============
    ["api", "vote"] -> require_auth(req, ctx, handle_vote)

    // ============== FEED ENDPOINTS ==============
    ["api", "feed"] -> require_auth(req, ctx, handle_get_feed)

    // ============== MESSAGING ENDPOINTS ==============
    ["api", "message", "inbox"] -> require_auth(req, ctx, handle_inbox)
    ["api", "message", "compose"] -> require_auth(req, ctx, handle_compose)

    _ -> wisp.not_found()
  }
}

// ============== AUTHENTICATION MIDDLEWARE ==============

fn require_auth(
  req: Request,
  ctx: ApiContext,
  handler: fn(Request, ApiContext, String) -> Response,
) -> Response {
  case get_session_token(req) {
    Ok(token) -> {
      let subject = process.new_subject()
      process.send(
        ctx.sessions,
        session_manager.GetUserFromSession(token, subject),
      )

      case process.receive(subject, 1000) {
        Ok(Some(user_id)) -> {
          // ✅ Session is valid, update last activity
          let update_subject = process.new_subject()
          process.send(
            ctx.sessions,
            session_manager.UpdateActivity(token, update_subject),
          )
          let _ = process.receive(update_subject, 500)

          handler(req, ctx, user_id)
        }
        Ok(None) -> unauthorized_response("Session expired or invalid")
        Error(_) -> unauthorized_response("Session validation timeout")
      }
    }
    Error(_) -> unauthorized_response("Authentication required. Please login.")
  }
}

fn get_session_token(req: Request) -> Result(String, Nil) {
  case list.key_find(req.headers, "authorization") {
    Ok(auth_header) -> {
      case string.starts_with(auth_header, "Bearer ") {
        True -> Ok(string.drop_start(auth_header, 7))
        False -> Error(Nil)
      }
    }
    Error(_) -> Error(Nil)
  }
}

// ============== ENDPOINT HANDLERS ==============

fn handle_register(req: Request, ctx: ApiContext) -> Response {
  case req.method {
    Post -> {
      use json <- wisp.require_json(req)

      case parse_register_body(json) {
        Ok(#(username, public_key)) -> {
          // ✅ Validate public key format
          case string.starts_with(public_key, "RSA-PUB-") {
            False ->
              error_response(
                400,
                "Invalid public key format. Must start with 'RSA-PUB-'",
              )
            True -> {
              let subject = process.new_subject()
              process.send(
                ctx.engine,
                RegisterAccountWithKey(username, public_key, subject),
              )

              case process.receive(subject, 2000) {
                Ok(Ok(user_id)) -> {
                  // ✅ Do NOT create session on register - user must login first
                  json_response(
                    200,
                    json.object([
                      #("success", json.bool(True)),
                      #("user_id", json.string(user_id)),
                      #("username", json.string(username)),
                      #(
                        "message",
                        json.string(
                          "Registration successful. Please login to start a session.",
                        ),
                      ),
                    ]),
                  )
                }
                Ok(Error(msg)) -> error_response(400, msg)
                Error(_) -> error_response(500, "Registration timeout")
              }
            }
          }
        }
        Error(msg) -> error_response(400, msg)
      }
    }
    _ -> method_not_allowed()
  }
}

fn handle_login(req: Request, ctx: ApiContext) -> Response {
  case req.method {
    Post -> {
      use json <- wisp.require_json(req)
      case parse_login_body(json) {
        Ok(#(username, index)) -> {
          let subject = process.new_subject()
          process.send(ctx.engine, Login(username, index, subject))

          case process.receive(subject, 1000) {
            Ok(Ok(user_id)) -> {
              // ✅ ENGINE VALIDATED AND MARKED USER ONLINE
              // Now create session
              let session_subject = process.new_subject()
              process.send(
                ctx.sessions,
                session_manager.CreateSession(
                  user_id,
                  username,
                  session_subject,
                ),
              )

              case process.receive(session_subject, 1000) {
                Ok(session_id) -> {
                  json_response(
                    200,
                    json.object([
                      #("success", json.bool(True)),
                      #("session_token", json.string(session_id)),
                      #("user_id", json.string(user_id)),
                      #("message", json.string("Login successful")),
                    ]),
                  )
                }
                Error(_) -> error_response(500, "Failed to create session")
              }
            }
            Ok(Error(msg)) -> error_response(404, msg)
            Error(_) -> error_response(500, "Login timeout")
          }
        }
        Error(msg) -> error_response(400, msg)
      }
    }
    _ -> method_not_allowed()
  }
}

fn handle_me(req: Request, ctx: ApiContext, user_id: String) -> Response {
  case req.method {
    Get -> {
      let subject = process.new_subject()
      process.send(ctx.engine, GetKarma(user_id, subject))

      case process.receive(subject, 1000) {
        Ok(Ok(karma)) -> {
          json_response(
            200,
            json.object([
              #("user_id", json.string(user_id)),
              #("karma", json.int(karma)),
            ]),
          )
        }
        Ok(Error(msg)) -> error_response(404, msg)
        Error(_) -> error_response(500, "Failed to get user info")
      }
    }
    _ -> method_not_allowed()
  }
}

fn handle_logout(req: Request, ctx: ApiContext, user_id: String) -> Response {
  case req.method {
    Post -> {
      case get_session_token(req) {
        Ok(token) -> {
          // ✅ MARK USER OFFLINE IN ENGINE
          let engine_subject = process.new_subject()
          process.send(ctx.engine, Logout(user_id, engine_subject))
          let _ = process.receive(engine_subject, 1000)

          // Delete session
          let session_subject = process.new_subject()
          process.send(
            ctx.sessions,
            session_manager.DeleteSession(token, session_subject),
          )
          let _ = process.receive(session_subject, 1000)

          json_response(
            200,
            json.object([
              #("success", json.bool(True)),
              #("message", json.string("Logged out successfully")),
            ]),
          )
        }
        Error(_) -> error_response(400, "No session token provided")
      }
    }
    _ -> method_not_allowed()
  }
}

// ✅ UPDATED ONLINE USERS - Query ENGINE instead of session manager
fn handle_online_users_public(_req: Request, ctx: ApiContext) -> Response {
  let subject = process.new_subject()
  process.send(ctx.engine, GetStats(subject))

  case process.receive(subject, 1000) {
    Ok(stats) -> {
      json_response(
        200,
        json.object([
          #("online_users", json.int(stats.online_users)),
          #("message", json.string("Active users currently logged in")),
        ]),
      )
    }
    Error(_) -> error_response(500, "Failed to get online users count")
  }
}

// ✅ NEW: Handler with index support
fn handle_user_public_key_with_index(
  _req: Request,
  ctx: ApiContext,
  username: String,
  index_str: String,
) -> Response {
  case int.parse(index_str) {
    Ok(index) -> {
      let user_id =
        string.concat(["user_", username, "_", int.to_string(index)])
      let subject = process.new_subject()
      process.send(ctx.engine, GetUserPublicKey(user_id, subject))

      case process.receive(subject, 1000) {
        Ok(Ok(public_key)) -> {
          json_response(
            200,
            json.object([
              #("username", json.string(username)),
              #("index", json.int(index)),
              #("user_id", json.string(user_id)),
              #("public_key", json.string(public_key)),
            ]),
          )
        }
        Ok(Error(msg)) -> error_response(404, msg)
        Error(_) -> error_response(500, "Timeout fetching public key")
      }
    }
    Error(_) -> error_response(400, "Invalid user index. Must be a number.")
  }
}

// ✅ KEEP OLD HANDLER for backward compatibility (defaults to index 0)
fn handle_user_public_key(
  _req: Request,
  ctx: ApiContext,
  username: String,
) -> Response {
  let user_id = string.concat(["user_", username, "_0"])
  let subject = process.new_subject()
  process.send(ctx.engine, GetUserPublicKey(user_id, subject))

  case process.receive(subject, 1000) {
    Ok(Ok(public_key)) -> {
      json_response(
        200,
        json.object([
          #("username", json.string(username)),
          #("index", json.int(0)),
          #("user_id", json.string(user_id)),
          #("public_key", json.string(public_key)),
        ]),
      )
    }
    Ok(Error(msg)) -> error_response(404, msg)
    Error(_) -> error_response(500, "Timeout fetching public key")
  }
}

fn handle_create_subreddit(
  req: Request,
  ctx: ApiContext,
  user_id: String,
) -> Response {
  case req.method {
    Post -> {
      use json <- wisp.require_json(req)

      case parse_create_subreddit_body(json) {
        Ok(name) -> {
          let subject = process.new_subject()
          process.send(ctx.engine, CreateSubreddit(name, user_id, subject))

          case process.receive(subject, 2000) {
            Ok(Ok(sub_id)) -> {
              json_response(
                201,
                json.object([
                  #("success", json.bool(True)),
                  #("subreddit_id", json.string(sub_id)),
                  #("name", json.string(name)),
                ]),
              )
            }
            Ok(Error(msg)) -> error_response(400, msg)
            Error(_) -> error_response(500, "Timeout creating subreddit")
          }
        }
        Error(msg) -> error_response(400, msg)
      }
    }
    _ -> method_not_allowed()
  }
}

fn handle_get_subreddit(
  _req: Request,
  ctx: ApiContext,
  name: String,
) -> Response {
  let sub_id = string.concat(["sub_", name, "_0"])
  let subject = process.new_subject()
  process.send(ctx.engine, GetSubredditInfo(sub_id, subject))

  case process.receive(subject, 1000) {
    Ok(Ok(subreddit)) -> {
      json_response(
        200,
        json.object([
          #("id", json.string(subreddit.subreddit_id)),
          #("name", json.string(subreddit.name)),
          #("member_count", json.int(subreddit.member_count)),
          #("creator", json.string(subreddit.creator)),
          #("created_at", json.int(subreddit.created_at)),
        ]),
      )
    }
    Ok(Error(msg)) -> error_response(404, msg)
    Error(_) -> error_response(500, "Timeout fetching subreddit")
  }
}

fn handle_subscribe(req: Request, ctx: ApiContext, user_id: String) -> Response {
  case req.method {
    Post -> {
      use json <- wisp.require_json(req)

      case parse_subscribe_body(json) {
        Ok(subreddit_id) -> {
          let subject = process.new_subject()
          process.send(
            ctx.engine,
            JoinSubreddit(user_id, subreddit_id, subject),
          )

          case process.receive(subject, 1000) {
            Ok(Ok(_)) -> {
              json_response(200, json.object([#("success", json.bool(True))]))
            }
            Ok(Error(msg)) -> error_response(400, msg)
            Error(_) -> error_response(500, "Timeout subscribing")
          }
        }
        Error(msg) -> error_response(400, msg)
      }
    }
    _ -> method_not_allowed()
  }
}

fn handle_unsubscribe(
  req: Request,
  ctx: ApiContext,
  user_id: String,
) -> Response {
  case req.method {
    Post -> {
      use json <- wisp.require_json(req)

      case parse_subscribe_body(json) {
        Ok(subreddit_id) -> {
          let subject = process.new_subject()
          process.send(
            ctx.engine,
            LeaveSubreddit(user_id, subreddit_id, subject),
          )

          case process.receive(subject, 1000) {
            Ok(Ok(_)) -> {
              json_response(200, json.object([#("success", json.bool(True))]))
            }
            Ok(Error(msg)) -> error_response(400, msg)
            Error(_) -> error_response(500, "Timeout unsubscribing")
          }
        }
        Error(msg) -> error_response(400, msg)
      }
    }
    _ -> method_not_allowed()
  }
}

fn handle_submit_post(
  req: Request,
  ctx: ApiContext,
  user_id: String,
) -> Response {
  case req.method {
    Post -> {
      use json <- wisp.require_json(req)

      case parse_submit_body(json) {
        Ok(#(subreddit_id, content, is_repost, signature)) -> {
          // ✅ Validate signature if provided
          case signature {
            Some(sig) -> {
              // Get user's public key
              let key_subject = process.new_subject()
              process.send(ctx.engine, GetUserPublicKey(user_id, key_subject))

              case process.receive(key_subject, 1000) {
                Ok(Ok(public_key)) -> {
                  // Verify signature
                  case
                    crypto_manager.verify_signature(content, sig, public_key)
                  {
                    Ok(True) -> {
                      // Signature valid, create post
                      create_post_internal(
                        ctx,
                        user_id,
                        subreddit_id,
                        content,
                        is_repost,
                        signature,
                      )
                    }
                    Ok(False) ->
                      error_response(400, "Invalid signature. Post rejected.")
                    Error(err) ->
                      error_response(
                        400,
                        "Signature verification failed: " <> err,
                      )
                  }
                }
                Ok(Error(_)) -> error_response(404, "User public key not found")
                Error(_) -> error_response(500, "Timeout fetching public key")
              }
            }
            None -> {
              // No signature provided - allow for backward compatibility
              create_post_internal(
                ctx,
                user_id,
                subreddit_id,
                content,
                is_repost,
                None,
              )
            }
          }
        }
        Error(msg) -> error_response(400, msg)
      }
    }
    _ -> method_not_allowed()
  }
}

fn create_post_internal(
  ctx: ApiContext,
  user_id: String,
  subreddit_id: String,
  content: String,
  is_repost: Bool,
  signature: option.Option(String),
) -> Response {
  let subject = process.new_subject()
  process.send(
    ctx.engine,
    CreatePost(user_id, subreddit_id, content, is_repost, signature, subject),
  )

  case process.receive(subject, 2000) {
    Ok(Ok(post_id)) -> {
      json_response(
        201,
        json.object([
          #("success", json.bool(True)),
          #("post_id", json.string(post_id)),
          #("signed", json.bool(option.is_some(signature))),
        ]),
      )
    }
    Ok(Error(msg)) -> error_response(400, msg)
    Error(_) -> error_response(500, "Timeout creating post")
  }
}

fn handle_create_comment(
  req: Request,
  ctx: ApiContext,
  user_id: String,
) -> Response {
  case req.method {
    Post -> {
      use json <- wisp.require_json(req)

      case parse_comment_body(json) {
        Ok(#(post_id, parent_id, content)) -> {
          let subject = process.new_subject()
          process.send(
            ctx.engine,
            CreateComment(user_id, post_id, parent_id, content, None, subject),
          )

          case process.receive(subject, 2000) {
            Ok(Ok(comment_id)) -> {
              json_response(
                201,
                json.object([
                  #("success", json.bool(True)),
                  #("comment_id", json.string(comment_id)),
                ]),
              )
            }
            Ok(Error(msg)) -> error_response(400, msg)
            Error(_) -> error_response(500, "Timeout creating comment")
          }
        }
        Error(msg) -> error_response(400, msg)
      }
    }
    _ -> method_not_allowed()
  }
}

fn handle_vote(req: Request, ctx: ApiContext, user_id: String) -> Response {
  case req.method {
    Post -> {
      use json <- wisp.require_json(req)

      case parse_vote_body(json) {
        Ok(#(target_id, vote_type, is_upvote)) -> {
          let subject = process.new_subject()

          case is_upvote {
            True ->
              process.send(
                ctx.engine,
                Upvote(user_id, target_id, vote_type, subject),
              )
            False ->
              process.send(
                ctx.engine,
                Downvote(user_id, target_id, vote_type, subject),
              )
          }

          case process.receive(subject, 1000) {
            Ok(Ok(_)) -> {
              json_response(200, json.object([#("success", json.bool(True))]))
            }
            Ok(Error(msg)) -> error_response(400, msg)
            Error(_) -> error_response(500, "Timeout voting")
          }
        }
        Error(msg) -> error_response(400, msg)
      }
    }
    _ -> method_not_allowed()
  }
}

fn handle_get_feed(_req: Request, ctx: ApiContext, user_id: String) -> Response {
  let subject = process.new_subject()
  process.send(ctx.engine, GetFeed(user_id, subject))

  case process.receive(subject, 2000) {
    Ok(Ok(posts)) -> {
      // ✅ Verify signatures for all posts
      let posts_with_verification =
        list.map(posts, fn(post) {
          let signature_valid = case post.signature {
            Some(sig) -> {
              let key_subject = process.new_subject()
              process.send(
                ctx.engine,
                GetUserPublicKey(post.author, key_subject),
              )

              case process.receive(key_subject, 1000) {
                Ok(Ok(public_key)) -> {
                  crypto_manager.verify_signature(post.content, sig, public_key)
                  |> result.unwrap(False)
                }
                _ -> False
              }
            }
            None -> True
          }

          #(post, signature_valid)
        })

      let posts_json =
        json.array(posts_with_verification, fn(post_tuple) {
          let #(post, sig_valid) = post_tuple

          json.object([
            #("id", json.string(post.id)),
            #("author", json.string(post.author)),
            #("content", json.string(post.content)),
            #("upvotes", json.int(post.upvotes)),
            #("downvotes", json.int(post.downvotes)),
            #("signature", case post.signature {
              Some(sig) -> json.string(sig)
              None -> json.null()
            }),
            #("signature_valid", json.bool(sig_valid)),
            #("is_repost", json.bool(post.is_repost)),
          ])
        })

      json_response(200, json.object([#("posts", posts_json)]))
    }
    Ok(Error(msg)) -> error_response(404, msg)
    Error(_) -> error_response(500, "Timeout fetching feed")
  }
}

fn handle_inbox(_req: Request, ctx: ApiContext, user_id: String) -> Response {
  let subject = process.new_subject()
  process.send(ctx.engine, GetDirectMessages(user_id, subject))

  case process.receive(subject, 1000) {
    Ok(Ok(messages)) -> {
      let messages_json =
        json.array(messages, fn(msg) {
          json.object([
            #("id", json.string(msg.id)),
            #("from", json.string(msg.from)),
            #("content", json.string(msg.content)),
            #("timestamp", json.int(msg.timestamp)),
          ])
        })

      json_response(200, json.object([#("messages", messages_json)]))
    }
    Ok(Error(msg)) -> error_response(404, msg)
    Error(_) -> error_response(500, "Timeout fetching messages")
  }
}

fn handle_compose(req: Request, ctx: ApiContext, user_id: String) -> Response {
  case req.method {
    Post -> {
      use json <- wisp.require_json(req)

      case parse_compose_body(json) {
        Ok(#(to_user, content)) -> {
          let subject = process.new_subject()
          process.send(
            ctx.engine,
            SendDirectMessage(user_id, to_user, content, subject),
          )

          case process.receive(subject, 1000) {
            Ok(Ok(_)) -> {
              json_response(200, json.object([#("success", json.bool(True))]))
            }
            Ok(Error(msg)) -> error_response(400, msg)
            Error(_) -> error_response(500, "Timeout sending message")
          }
        }
        Error(msg) -> error_response(400, msg)
      }
    }
    _ -> method_not_allowed()
  }
}

// ✅ UPDATED STATS - Engine now provides online_users directly
fn handle_stats(_req: Request, ctx: ApiContext) -> Response {
  let subject = process.new_subject()
  process.send(ctx.engine, GetStats(subject))

  case process.receive(subject, 1000) {
    Ok(stats) -> {
      json_response(
        200,
        json.object([
          #("total_users", json.int(stats.total_users)),
          #("total_subreddits", json.int(stats.total_subreddits)),
          #("total_posts", json.int(stats.total_posts)),
          #("total_comments", json.int(stats.total_comments)),
          #("online_users", json.int(stats.online_users)),
        ]),
      )
    }
    Error(_) -> error_response(500, "Timeout fetching stats")
  }
}

// ============== RESPONSE HELPERS ==============

fn json_response(status: Int, body: json.Json) -> Response {
  let json_string = json.to_string_tree(body) |> string_tree.to_string
  wisp.json_response(json_string, status)
}

fn error_response(status: Int, message: String) -> Response {
  json_response(
    status,
    json.object([
      #("error", json.bool(True)),
      #("message", json.string(message)),
    ]),
  )
}

fn unauthorized_response(message: String) -> Response {
  error_response(401, message)
}

fn method_not_allowed() -> Response {
  error_response(405, "Method not allowed")
}

// ============== JSON PARSING HELPERS ==============

fn parse_register_body(json_value: Dynamic) -> Result(#(String, String), String) {
  let username_result = get_string_field(json_value, "username")
  let public_key_result = get_string_field(json_value, "public_key")

  case username_result, public_key_result {
    Ok(username), Ok(key) -> Ok(#(username, key))
    Error(_), _ -> Error("Missing username field")
    _, Error(_) -> Error("Missing public_key field")
  }
}

fn parse_login_body(json_value: Dynamic) -> Result(#(String, Int), String) {
  case
    get_string_field(json_value, "username"),
    get_int_field(json_value, "index")
  {
    Ok(username), Ok(index) -> Ok(#(username, index))
    Error(_), _ -> Error("Missing username field")
    _, Error(_) -> Error("Missing index field")
  }
}

fn parse_create_subreddit_body(json_value: Dynamic) -> Result(String, String) {
  get_string_field(json_value, "name")
  |> result.map_error(fn(_) { "Missing subreddit name" })
}

fn parse_subscribe_body(json_value: Dynamic) -> Result(String, String) {
  get_string_field(json_value, "subreddit_id")
  |> result.map_error(fn(_) { "Missing subreddit_id" })
}

fn parse_submit_body(
  json_value: Dynamic,
) -> Result(#(String, String, Bool, option.Option(String)), String) {
  case
    get_string_field(json_value, "subreddit_id"),
    get_string_field(json_value, "content")
  {
    Ok(sub), Ok(content) -> {
      let is_repost =
        get_bool_field(json_value, "is_repost")
        |> result.unwrap(False)

      let signature =
        get_string_field(json_value, "signature")
        |> result.map(Some)
        |> result.unwrap(None)

      Ok(#(sub, content, is_repost, signature))
    }
    Error(_), _ -> Error("Missing subreddit_id")
    _, Error(_) -> Error("Missing content")
  }
}

fn parse_comment_body(
  json_value: Dynamic,
) -> Result(#(String, option.Option(String), String), String) {
  case
    get_string_field(json_value, "post_id"),
    get_string_field(json_value, "content")
  {
    Ok(post_id), Ok(content) -> {
      let parent_id =
        get_string_field(json_value, "parent_id")
        |> result.map(Some)
        |> result.unwrap(None)

      Ok(#(post_id, parent_id, content))
    }
    Error(_), _ -> Error("Missing post_id")
    _, Error(_) -> Error("Missing content")
  }
}

fn parse_vote_body(
  json_value: Dynamic,
) -> Result(#(String, engine.VoteType, Bool), String) {
  case
    get_string_field(json_value, "target_id"),
    get_string_field(json_value, "vote_type"),
    get_string_field(json_value, "direction")
  {
    Ok(target_id), Ok(vote_type_str), Ok(direction) -> {
      let vote_type = case vote_type_str {
        "post" -> Ok(VotePost)
        "comment" -> Ok(VoteComment)
        _ -> Error("Invalid vote_type. Use 'post' or 'comment'")
      }

      case vote_type {
        Ok(vt) -> {
          let is_upvote = case direction {
            "up" -> Ok(True)
            "down" -> Ok(False)
            _ -> Error("Invalid direction. Use 'up' or 'down'")
          }

          case is_upvote {
            Ok(up) -> Ok(#(target_id, vt, up))
            Error(e) -> Error(e)
          }
        }
        Error(e) -> Error(e)
      }
    }
    Error(_), _, _ -> Error("Missing target_id")
    _, Error(_), _ -> Error("Missing vote_type")
    _, _, Error(_) -> Error("Missing direction")
  }
}

fn parse_compose_body(json_value: Dynamic) -> Result(#(String, String), String) {
  case
    get_string_field(json_value, "to"),
    get_string_field(json_value, "content")
  {
    Ok(to), Ok(content) -> Ok(#(to, content))
    Error(_), _ -> Error("Missing 'to' field")
    _, Error(_) -> Error("Missing content")
  }
}

// ============== DYNAMIC HELPERS ==============

fn get_string_field(data: Dynamic, field_name: String) -> Result(String, Nil) {
  let decoder = {
    use value <- decode.field(field_name, decode.string)
    decode.success(value)
  }
  decode.run(data, decoder)
  |> result.replace_error(Nil)
}

fn get_bool_field(data: Dynamic, field_name: String) -> Result(Bool, Nil) {
  let decoder = {
    use value <- decode.field(field_name, decode.bool)
    decode.success(value)
  }
  decode.run(data, decoder)
  |> result.replace_error(Nil)
}

fn get_int_field(data: Dynamic, field_name: String) -> Result(Int, Nil) {
  let decoder = {
    use value <- decode.field(field_name, decode.int)
    decode.success(value)
  }

  decode.run(data, decoder)
  |> result.replace_error(Nil)
}
