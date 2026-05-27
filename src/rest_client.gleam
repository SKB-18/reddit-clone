import argv
import crypto_manager
import gleam/int
import gleam/io
import gleam/json
import gleam/list
import gleam/string
import key_manager
import simple_http_client

pub fn main() {
  let args = argv.load().arguments

  case args {
    [] -> print_usage()
    ["--help"] -> print_usage()
    ["register", username] -> handle_register(username)
    ["login", username] -> handle_login(username)
    ["login", username, index_str] -> {
      // Login with specific index for duplicate usernames
      case int.parse(index_str) {
        Ok(index) -> perform_login_with_index(username, index)
        Error(_) -> {
          io.println("❌ Invalid index. Must be a number.")
          io.println("Usage: gleam run -m rest_client login <username> <index>")
        }
      }
    }
    ["logout", token] -> handle_logout(token)
    ["me", token] -> handle_me(token)
    ["online"] -> handle_online_users()
    ["list-keys"] -> handle_list_keys()

    ["create-subreddit", token, name] -> handle_create_subreddit(token, name)
    ["get-subreddit", name] -> handle_get_subreddit(name)
    ["subscribe", token, subreddit] -> handle_subscribe(token, subreddit)
    ["unsubscribe", token, subreddit] -> handle_unsubscribe(token, subreddit)

    ["post", token, subreddit, ..content_parts] -> {
      let content = string.join(content_parts, " ")
      handle_post_auto(token, subreddit, content)
    }

    ["post-unsigned", token, subreddit, ..content_parts] -> {
      let content = string.join(content_parts, " ")
      handle_post_unsigned(token, subreddit, content)
    }

    ["comment", token, post_id, ..content_parts] -> {
      let content = string.join(content_parts, " ")
      handle_comment(token, post_id, content)
    }
    ["reply", token, post_id, parent_id, ..content_parts] -> {
      let content = string.join(content_parts, " ")
      handle_reply(token, post_id, parent_id, content)
    }

    // ✅ Direct messaging commands
    ["message", "compose", token, to_user, ..content_parts] -> {
      let content = string.join(content_parts, " ")
      handle_message_compose(token, to_user, content)
    }
    ["message", "inbox", token] -> handle_message_inbox(token)

    ["vote", token, target_id, vote_type, direction] ->
      handle_vote(token, target_id, vote_type, direction)
    ["feed", token] -> handle_feed(token)
    ["stats"] -> handle_stats()

    // ✅ FIXED: Support index for duplicate usernames
    ["get-key", username] -> handle_get_public_key(username, 0)
    ["get-key", username, index_str] -> {
      case int.parse(index_str) {
        Ok(index) -> handle_get_public_key(username, index)
        Error(_) -> {
          io.println("❌ Invalid index. Must be a number.")
          io.println(
            "Usage: gleam run -m rest_client get-key <username> [index]",
          )
        }
      }
    }

    _ -> {
      io.println("❌ Unknown command. Use --help for usage.")
    }
  }
}

fn print_usage() {
  io.println(
    "\n=== 🔐 Reddit Clone REST Client (with RSA-2048 Signatures) ===\n",
  )
  io.println("Usage: gleam run -m rest_client [COMMAND] [ARGS]\n")
  io.println("📝 Authentication Commands:")
  io.println(
    "  register <username>                  - Register with auto-generated RSA-2048 keypair",
  )
  io.println(
    "  login <username>                     - Login (auto-selects if single account)",
  )
  io.println(
    "  login <username> <index>             - Login to specific account (for duplicates)",
  )
  io.println("  logout <token>                       - Logout and end session")
  io.println(
    "  me <token>                           - Get your user info and karma",
  )
  io.println(
    "  online                               - Check how many users are online",
  )
  io.println(
    "  list-keys                            - List all stored private keys",
  )
  io.println("")
  io.println("📂 Subreddit Commands:")
  io.println("  create-subreddit <token> <name>      - Create a new subreddit")
  io.println(
    "  get-subreddit <name>                 - Get subreddit information",
  )
  io.println("  subscribe <token> <subreddit_id>     - Subscribe to subreddit")
  io.println(
    "  unsubscribe <token> <subreddit_id>   - Unsubscribe from subreddit",
  )
  io.println("")
  io.println("📝 Content Commands:")
  io.println(
    "  post <token> <subreddit_id> <content>         - Create SIGNED post",
  )
  io.println(
    "  post-unsigned <token> <subreddit_id> <content> - Create unsigned post",
  )
  io.println(
    "  comment <token> <post_id> <content>           - Comment on post",
  )
  io.println(
    "  reply <token> <post_id> <parent_id> <content> - Reply to comment",
  )
  io.println("")
  io.println("⬆️ Voting Commands:")
  io.println(
    "  vote <token> <id> <type> <dir>       - Vote (type: post/comment, dir: up/down)",
  )
  io.println("")
  io.println("📰 Feed Commands:")
  io.println(
    "  feed <token>                         - Get your personalized feed",
  )
  io.println("")
  io.println("📊 Info Commands:")
  io.println("  stats                                - System statistics")
  io.println(
    "  get-key <username> [index]           - Get user's RSA public key",
  )
  io.println("")
  io.println("💡 Examples:")
  io.println("  gleam run -m rest_client register kaushik")
  io.println(
    "  gleam run -m rest_client register kaushik  # Creates kaushik_1.pem",
  )
  io.println(
    "  gleam run -m rest_client login kaushik     # Auto-selects if only one",
  )
  io.println(
    "  gleam run -m rest_client login kaushik 1   # Login to second account",
  )
  io.println(
    "  gleam run -m rest_client list-keys         # See all .pem files",
  )
  io.println(
    "  gleam run -m rest_client get-key kaushik   # Get kaushik_0 public key",
  )
  io.println(
    "  gleam run -m rest_client get-key kaushik 1 # Get kaushik_1 public key",
  )
  io.println("")
  io.println("🔐 Security Notes:")
  io.println("  - Private keys stored as: <username>_<index>.pem")
  io.println("  - Each duplicate username gets unique .pem file")
  io.println("  - NEVER share your private key files!")
  io.println("  - Public keys are safely stored on server")
  io.println("")
}

fn handle_register(username: String) {
  io.println("\n>>> 🔐 Registering user: " <> username)

  // Get next available index for this username
  let key_index = key_manager.get_next_key_index(username)
  let expected_user_id =
    string.concat(["user_", username, "_", int.to_string(key_index)])

  io.println(string.concat(["  ℹ️  This will be: ", expected_user_id]))

  // Check existing keys for this username
  let existing_keys = key_manager.list_user_key_indices(username)
  case existing_keys {
    [] -> Nil
    keys -> {
      io.println(
        string.concat([
          "  ⚠️  Found ",
          int.to_string(list.length(keys)),
          " existing key(s) for '",
          username,
          "':",
        ]),
      )
      list.each(keys, fn(idx) {
        io.println(
          string.concat(["    - ", username, "_", int.to_string(idx), ".pem"]),
        )
      })
      io.println("")
    }
  }

  // Generate RSA-2048 keypair
  io.println("  ⏳ Generating RSA-2048 keypair...")
  let keypair = crypto_manager.generate_keypair()
  io.println("  ✓ Keypair generated")

  // Show first 60 chars of public key
  let pub_key_preview = string.slice(keypair.public_key, 0, 60) <> "..."
  io.println(string.concat(["  📋 Public Key Preview: ", pub_key_preview]))

  // Save private key to LOCAL FILE with index
  let filename = username <> "_" <> int.to_string(key_index) <> ".pem"
  case
    key_manager.save_private_key_indexed(
      username,
      key_index,
      keypair.private_key,
    )
  {
    Ok(_) -> {
      io.println(string.concat(["  ✓ Private key saved to: ", filename]))
      io.println("  🔒 KEEP THIS FILE SECURE AND NEVER SHARE IT!")
      io.println("")

      // Register with server
      register_with_server(username, key_index, keypair.public_key)
    }
    Error(err) -> {
      io.println(string.concat(["  ❌ Error saving private key: ", err]))
      io.println("")
      Nil
    }
  }
}

fn register_with_server(username: String, index: Int, public_key: String) -> Nil {
  let body =
    json.object([
      #("username", json.string(username)),
      #("public_key", json.string(public_key)),
    ])
    |> json.to_string

  io.println("  ⏳ Registering with server (sending PUBLIC key only)...")

  case
    simple_http_client.post(
      "localhost",
      8080,
      "/api/register",
      [#("Content-Type", "application/json")],
      body,
    )
  {
    Ok(response) -> {
      io.println(
        string.concat(["  Response (", int.to_string(response.status), "):"]),
      )
      io.println(string.concat(["  ", response.body]))
      io.println("\n✅ Registration complete!")

      let filename = username <> "_" <> int.to_string(index) <> ".pem"
      let user_id = "user_" <> username <> "_" <> int.to_string(index)
      io.println(string.concat(["📌 Your private key: ", filename]))
      io.println(string.concat(["📌 Your user ID: ", user_id]))
      io.println(
        string.concat([
          "📋 Public key (first 80 chars): ",
          string.slice(public_key, 0, 80),
          "...",
        ]),
      )
    }
    Error(err) -> {
      io.println(string.concat(["  ❌ Error: ", err]))
    }
  }
}

fn handle_login(username: String) {
  io.println(string.concat(["\n>>> 🔑 Logging in: ", username]))

  // Check for existing keys
  let existing_indices = key_manager.list_user_key_indices(username)

  case existing_indices {
    [] -> {
      io.println(
        string.concat(["  ❌ Error: No private keys found for ", username]),
      )
      io.println(
        string.concat([
          "  Please register first: gleam run -m rest_client register ",
          username,
        ]),
      )
      Nil
    }
    [single_index] -> {
      // Only one key exists, use it
      let filename = username <> "_" <> int.to_string(single_index) <> ".pem"
      io.println(string.concat(["  ✓ Found private key: ", filename]))
      perform_login_with_index(username, single_index)
    }
    multiple_indices -> {
      // Multiple keys exist, ask user which one
      io.println(
        string.concat([
          "  ℹ️  Found ",
          int.to_string(list.length(multiple_indices)),
          " private keys for '",
          username,
          "':",
        ]),
      )
      list.each(multiple_indices, fn(idx) {
        let user_id =
          string.concat(["user_", username, "_", int.to_string(idx)])
        let filename = username <> "_" <> int.to_string(idx) <> ".pem"
        io.println(
          string.concat([
            "    [",
            int.to_string(idx),
            "] ",
            filename,
            " → ",
            user_id,
          ]),
        )
      })

      io.println("\n  ⚠️  Multiple accounts found! Specify which one:")
      io.println(
        string.concat([
          "  Usage: gleam run -m rest_client login ",
          username,
          " <index>",
        ]),
      )
      io.println(
        string.concat([
          "  Example: gleam run -m rest_client login ",
          username,
          " 0",
        ]),
      )
      Nil
    }
  }
}

fn perform_login_with_index(username: String, index: Int) -> Nil {
  let user_id = string.concat(["user_", username, "_", int.to_string(index)])

  let body =
    json.object([
      #("username", json.string(username)),
      #("index", json.int(index)),
    ])
    |> json.to_string

  case
    simple_http_client.post(
      "localhost",
      8080,
      "/api/login",
      [#("Content-Type", "application/json")],
      body,
    )
  {
    Ok(response) -> {
      io.println(
        string.concat(["  Response (", int.to_string(response.status), "):"]),
      )
      io.println(string.concat(["  ", response.body]))
      io.println("✅ Login successful!")
      io.println(string.concat(["   Logged in as: ", user_id]))
    }
    Error(err) -> io.println(string.concat(["❌ Error: ", err]))
  }
}

fn handle_logout(token: String) {
  io.println("\n>>> 👋 Logging out...")

  case
    simple_http_client.post(
      "localhost",
      8080,
      "/api/logout",
      [
        #("Content-Type", "application/json"),
        #("Authorization", "Bearer " <> token),
      ],
      "",
    )
  {
    Ok(response) -> {
      io.println("  Response (" <> int.to_string(response.status) <> "):")
      io.println("  " <> response.body)
      io.println("\n✅ Logged out successfully")
    }
    Error(err) -> {
      io.println("  ❌ Error: " <> err)
    }
  }
}

fn handle_online_users() {
  io.println("\n>>> 👥 Checking online users...")

  case
    simple_http_client.get("localhost", 8080, "/api/online", [
      #("Authorization", "Bearer dummy"),
    ])
  {
    Ok(response) -> {
      io.println("  Response (" <> int.to_string(response.status) <> "):")
      io.println("  " <> response.body)
    }
    Error(err) -> {
      io.println("  ❌ Error: " <> err)
    }
  }
}

fn handle_list_keys() {
  io.println("\n>>> 🔑 Stored Private Keys:")

  let all_keys = key_manager.list_stored_keys()

  case all_keys {
    [] -> {
      io.println("  No private keys found in current directory")
      io.println("  Register a user to generate a keypair")
    }
    keys -> {
      io.println(
        string.concat([
          "  Found ",
          int.to_string(list.length(keys)),
          " key file(s):",
        ]),
      )

      list.each(keys, fn(filename) {
        io.println(string.concat(["  📁 ", filename]))
      })
    }
  }
  io.println("")
}

fn handle_me(token: String) {
  io.println("\n>>> 👤 Getting user info...")

  case
    simple_http_client.get("localhost", 8080, "/api/me", [
      #("Authorization", "Bearer " <> token),
    ])
  {
    Ok(response) -> {
      io.println("  Response (" <> int.to_string(response.status) <> "):")
      io.println("  " <> response.body)
    }
    Error(err) -> {
      io.println("  ❌ Error: " <> err)
    }
  }
}

fn handle_post_auto(token: String, subreddit_id: String, content: String) {
  io.println(">>> 📝 Creating SIGNED post in: " <> subreddit_id)
  io.println("    Content: " <> content)

  // STEP 1: Get user_id from session token
  io.println("  🔍 Identifying user from session token...")
  case
    simple_http_client.get("localhost", 8080, "/api/me", [
      #("Authorization", "Bearer " <> token),
    ])
  {
    Ok(response) -> {
      case response.status {
        200 -> {
          // STEP 2: Parse user_id from response
          case extract_user_id(response.body) {
            Ok(user_id) -> {
              io.println("  ✓ Authenticated as: " <> user_id)

              // STEP 3: Parse username and index from user_id
              case parse_user_id(user_id) {
                Ok(#(username, index)) -> {
                  let keyfile =
                    username <> "_" <> int.to_string(index) <> ".pem"
                  io.println("  📂 Loading private key: " <> keyfile)

                  // STEP 4: Load the CORRECT user's private key
                  case key_manager.load_private_key_indexed(username, index) {
                    Ok(private_key) -> {
                      io.println("  ✓ Private key loaded from file")
                      io.println("  ⏳ Signing post with RSA-2048...")

                      let signature =
                        crypto_manager.sign_content(content, private_key)
                      io.println("  ✓ Signature generated")

                      // STEP 5: Submit signed post
                      let body =
                        json.object([
                          #("subreddit_id", json.string(subreddit_id)),
                          #("content", json.string(content)),
                          #("is_repost", json.bool(False)),
                          #("signature", json.string(signature)),
                        ])
                        |> json.to_string

                      case
                        simple_http_client.post(
                          "localhost",
                          8080,
                          "/api/submit",
                          [
                            #("Content-Type", "application/json"),
                            #("Authorization", "Bearer " <> token),
                          ],
                          body,
                        )
                      {
                        Ok(post_response) -> {
                          io.println(
                            "  Response ("
                            <> int.to_string(post_response.status)
                            <> "):",
                          )
                          io.println("  " <> post_response.body)

                          case post_response.status {
                            201 ->
                              io.println(
                                "\n✅ Signed post created successfully!",
                              )
                            400 ->
                              io.println(
                                "\n❌ Post rejected - check error message above",
                              )
                            _ -> Nil
                          }
                        }
                        Error(err) ->
                          io.println("  ❌ Error submitting post: " <> err)
                      }
                    }
                    Error(_) -> {
                      io.println("  ❌ Error: Private key not found!")
                      io.println("  Expected file: " <> keyfile)
                      io.println(
                        "  Make sure this user has registered and the .pem file exists",
                      )
                    }
                  }
                }
                Error(_) ->
                  io.println("  ❌ Error: Could not parse user_id format")
              }
            }
            Error(_) ->
              io.println("  ❌ Error: Could not extract user_id from response")
          }
        }
        401 -> {
          io.println("  ❌ Error: Session expired or invalid")
          io.println("  Please login again")
        }
        _ -> {
          io.println(
            "  ❌ Error: Unexpected response ("
            <> int.to_string(response.status)
            <> ")",
          )
          io.println("  " <> response.body)
        }
      }
    }
    Error(err) -> io.println("  ❌ Error connecting to server: " <> err)
  }
}

// Helper to extract "user_yagnesh_0" from {"user_id":"user_yagnesh_0","karma":0}
fn extract_user_id(json_body: String) -> Result(String, Nil) {
  case string.split(json_body, "\"user_id\":\"") {
    [_, rest] -> {
      case string.split(rest, "\"") {
        [user_id, ..] -> Ok(user_id)
        _ -> Error(Nil)
      }
    }
    _ -> Error(Nil)
  }
}

// Helper to parse "user_kaushik_0" into ("kaushik", 0)
fn parse_user_id(user_id: String) -> Result(#(String, Int), Nil) {
  case string.starts_with(user_id, "user_") {
    True -> {
      let without_prefix = string.drop_start(user_id, 5)
      let parts = string.split(without_prefix, "_")

      case list.reverse(parts) {
        [index_str, ..rest] -> {
          case int.parse(index_str) {
            Ok(index) -> {
              let username = string.join(list.reverse(rest), "_")
              Ok(#(username, index))
            }
            Error(_) -> Error(Nil)
          }
        }
        _ -> Error(Nil)
      }
    }
    False -> Error(Nil)
  }
}

fn handle_post_unsigned(token: String, subreddit_id: String, content: String) {
  io.println("\n>>> 📝 Creating unsigned post in: " <> subreddit_id)
  io.println("    Content: " <> content)

  let body =
    json.object([
      #("subreddit_id", json.string(subreddit_id)),
      #("content", json.string(content)),
      #("is_repost", json.bool(False)),
    ])
    |> json.to_string

  case
    simple_http_client.post(
      "localhost",
      8080,
      "/api/submit",
      [
        #("Content-Type", "application/json"),
        #("Authorization", "Bearer " <> token),
      ],
      body,
    )
  {
    Ok(response) -> {
      io.println("  Response (" <> int.to_string(response.status) <> "):")
      io.println("  " <> response.body)
    }
    Error(err) -> {
      io.println("  ❌ Error: " <> err)
    }
  }
}

fn handle_create_subreddit(token: String, name: String) {
  io.println("\n>>> 📂 Creating subreddit: " <> name)

  let body = json.object([#("name", json.string(name))]) |> json.to_string

  case
    simple_http_client.post(
      "localhost",
      8080,
      "/api/subreddits/create",
      [
        #("Content-Type", "application/json"),
        #("Authorization", "Bearer " <> token),
      ],
      body,
    )
  {
    Ok(response) -> {
      io.println("  Response (" <> int.to_string(response.status) <> "):")
      io.println("  " <> response.body)
    }
    Error(err) -> {
      io.println("  ❌ Error: " <> err)
    }
  }
}

fn handle_get_subreddit(name: String) {
  io.println("\n>>> 📂 Getting subreddit info: " <> name)

  let path = "/api/subreddits/" <> name

  case simple_http_client.get("localhost", 8080, path, []) {
    Ok(response) -> {
      io.println("  Response (" <> int.to_string(response.status) <> "):")
      io.println("  " <> response.body)
    }
    Error(err) -> {
      io.println("  ❌ Error: " <> err)
    }
  }
}

fn handle_subscribe(token: String, subreddit_id: String) {
  io.println("\n>>> ➕ Subscribing to: " <> subreddit_id)

  let body =
    json.object([#("subreddit_id", json.string(subreddit_id))])
    |> json.to_string

  case
    simple_http_client.post(
      "localhost",
      8080,
      "/api/subscribe",
      [
        #("Content-Type", "application/json"),
        #("Authorization", "Bearer " <> token),
      ],
      body,
    )
  {
    Ok(response) -> {
      io.println("  Response (" <> int.to_string(response.status) <> "):")
      io.println("  " <> response.body)
    }
    Error(err) -> {
      io.println("  ❌ Error: " <> err)
    }
  }
}

fn handle_unsubscribe(token: String, subreddit_id: String) {
  io.println("\n>>> ➖ Unsubscribing from: " <> subreddit_id)

  let body =
    json.object([#("subreddit_id", json.string(subreddit_id))])
    |> json.to_string

  case
    simple_http_client.post(
      "localhost",
      8080,
      "/api/unsubscribe",
      [
        #("Content-Type", "application/json"),
        #("Authorization", "Bearer " <> token),
      ],
      body,
    )
  {
    Ok(response) -> {
      io.println("  Response (" <> int.to_string(response.status) <> "):")
      io.println("  " <> response.body)
    }
    Error(err) -> {
      io.println("  ❌ Error: " <> err)
    }
  }
}

fn handle_comment(token: String, post_id: String, content: String) {
  io.println("\n>>> 💬 Commenting on post: " <> post_id)

  let body =
    json.object([
      #("post_id", json.string(post_id)),
      #("content", json.string(content)),
    ])
    |> json.to_string

  case
    simple_http_client.post(
      "localhost",
      8080,
      "/api/comments/create",
      [
        #("Content-Type", "application/json"),
        #("Authorization", "Bearer " <> token),
      ],
      body,
    )
  {
    Ok(response) -> {
      io.println("  Response (" <> int.to_string(response.status) <> "):")
      io.println("  " <> response.body)
    }
    Error(err) -> {
      io.println("  ❌ Error: " <> err)
    }
  }
}

fn handle_reply(
  token: String,
  post_id: String,
  parent_id: String,
  content: String,
) {
  io.println(
    "\n>>> 💬 Replying to comment: " <> parent_id <> " on post: " <> post_id,
  )

  let body =
    json.object([
      #("post_id", json.string(post_id)),
      #("parent_id", json.string(parent_id)),
      #("content", json.string(content)),
    ])
    |> json.to_string

  case
    simple_http_client.post(
      "localhost",
      8080,
      "/api/comments/create",
      [
        #("Content-Type", "application/json"),
        #("Authorization", "Bearer " <> token),
      ],
      body,
    )
  {
    Ok(response) -> {
      io.println("  Response (" <> int.to_string(response.status) <> "):")
      io.println("  " <> response.body)
    }
    Error(err) -> {
      io.println("  ❌ Error: " <> err)
    }
  }
}

fn handle_message_compose(token: String, to_user: String, content: String) {
  io.println("\n>>> 💬 Composing message to: " <> to_user)

  let body =
    json.object([
      #("to", json.string(to_user)),
      #("content", json.string(content)),
    ])
    |> json.to_string

  case
    simple_http_client.post(
      "localhost",
      8080,
      "/api/message/compose",
      [
        #("Content-Type", "application/json"),
        #("Authorization", "Bearer " <> token),
      ],
      body,
    )
  {
    Ok(response) -> {
      io.println("  Response (" <> int.to_string(response.status) <> "):")
      io.println("  " <> response.body)
    }
    Error(err) -> {
      io.println("  ❌ Error: " <> err)
    }
  }
}

fn handle_message_inbox(token: String) {
  io.println("\n>>> 📥 Checking inbox...")

  case
    simple_http_client.get("localhost", 8080, "/api/message/inbox", [
      #("Authorization", "Bearer " <> token),
    ])
  {
    Ok(response) -> {
      io.println("  Response (" <> int.to_string(response.status) <> "):")
      io.println("  " <> response.body)
    }
    Error(err) -> {
      io.println("  ❌ Error: " <> err)
    }
  }
}

fn handle_vote(
  token: String,
  target_id: String,
  vote_type: String,
  direction: String,
) {
  io.println(
    "\n>>> ⬆️ Voting " <> direction <> " on " <> vote_type <> ": " <> target_id,
  )

  let body =
    json.object([
      #("target_id", json.string(target_id)),
      #("vote_type", json.string(vote_type)),
      #("direction", json.string(direction)),
    ])
    |> json.to_string

  case
    simple_http_client.post(
      "localhost",
      8080,
      "/api/vote",
      [
        #("Content-Type", "application/json"),
        #("Authorization", "Bearer " <> token),
      ],
      body,
    )
  {
    Ok(response) -> {
      io.println("  Response (" <> int.to_string(response.status) <> "):")
      io.println("  " <> response.body)
    }
    Error(err) -> {
      io.println("  ❌ Error: " <> err)
    }
  }
}

fn handle_feed(token: String) {
  io.println("\n>>> 📰 Fetching your feed...")

  case
    simple_http_client.get("localhost", 8080, "/api/feed", [
      #("Authorization", "Bearer " <> token),
    ])
  {
    Ok(response) -> {
      io.println("  Response (" <> int.to_string(response.status) <> "):")
      io.println("  " <> response.body)
    }
    Error(err) -> {
      io.println("  ❌ Error: " <> err)
    }
  }
}

fn handle_stats() {
  io.println("\n>>> 📊 Fetching system statistics...")

  case simple_http_client.get("localhost", 8080, "/api/stats", []) {
    Ok(response) -> {
      io.println("  Response (" <> int.to_string(response.status) <> "):")
      io.println("  " <> response.body)
    }
    Error(err) -> {
      io.println("  ❌ Error: " <> err)
    }
  }
}

// ✅ FIXED: Now supports index for duplicate usernames
fn handle_get_public_key(username: String, index: Int) {
  let user_id = "user_" <> username <> "_" <> int.to_string(index)
  io.println("\n>>> 🔑 Getting public key for: " <> user_id)

  let path =
    "/api/user/" <> username <> "/" <> int.to_string(index) <> "/about.json"

  case simple_http_client.get("localhost", 8080, path, []) {
    Ok(response) -> {
      io.println("  Response (" <> int.to_string(response.status) <> "):")
      io.println("  " <> response.body)
    }
    Error(err) -> {
      io.println("  ❌ Error: " <> err)
    }
  }
}
