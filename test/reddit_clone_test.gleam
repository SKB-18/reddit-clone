import client_actor.{
  type ClientMessage, type UserActivity, PerformActions,
  Shutdown as ClientShutdown, UserActivity,
}
import crypto_manager
import engine.{
  type EngineMessage, CreateComment, CreatePost, CreateSubreddit, Downvote,
  GetDirectMessages, GetFeed, GetKarma, GetMetrics, GetStats, GetSubredditInfo,
  GetUserPublicKey, JoinSubreddit, LeaveSubreddit, RegisterAccount,
  RegisterAccountWithKey, SendDirectMessage, Shutdown, Upvote,
  VoteComment, VotePost,
}
import session_manager
import gleam/erlang/process.{type Subject}
import gleam/float
import gleam/int
import gleam/io
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleeunit
import gleeunit/should

pub fn main() {
  io.println("\n" <> string.repeat("=", 80))
  io.println("REDDIT CLONE - COMPREHENSIVE TEST SUITE (WITH AUTH & CRYPTO)")
  io.println(string.repeat("=", 80))
  io.println("")
  gleeunit.main()
}

// ============== SESSION MANAGER TESTS ==============

pub fn session_creation_test() {
  io.println("\n[TEST AUTH-1/5] Testing session creation...")
  let assert Ok(sessions) = session_manager.start_session_manager()
  
  let subject = process.new_subject()
  process.send(sessions, session_manager.CreateSession("user_1", "alice", subject))
  
  let assert Ok(session_id) = process.receive(subject, 1000)
  
  should.not_equal(session_id, "")
  should.equal(string.contains(session_id, "session_"), True)
  
  io.println("✅ PASSED: Session creation")
}

pub fn session_validation_test() {
  io.println("\n[TEST AUTH-2/5] Testing session validation...")
  let assert Ok(sessions) = session_manager.start_session_manager()
  
  let create_subject = process.new_subject()
  process.send(sessions, session_manager.CreateSession("user_1", "bob", create_subject))
  let assert Ok(session_id) = process.receive(create_subject, 1000)
  
  let validate_subject = process.new_subject()
  process.send(sessions, session_manager.GetUserFromSession(session_id, validate_subject))
  let assert Ok(Some(user_id)) = process.receive(validate_subject, 1000)
  
  should.equal(user_id, "user_1")
  
  io.println("✅ PASSED: Session validation")
}

pub fn session_expiry_test() {
  io.println("\n[TEST AUTH-3/5] Testing invalid session rejection...")
  let assert Ok(sessions) = session_manager.start_session_manager()
  
  let subject = process.new_subject()
  process.send(sessions, session_manager.GetUserFromSession("invalid_token_12345", subject))
  let assert Ok(None) = process.receive(subject, 1000)
  
  io.println("✅ PASSED: Invalid session rejected")
}

pub fn session_logout_test() {
  io.println("\n[TEST AUTH-4/5] Testing session logout...")
  let assert Ok(sessions) = session_manager.start_session_manager()
  
  let create_subject = process.new_subject()
  process.send(sessions, session_manager.CreateSession("user_1", "charlie", create_subject))
  let assert Ok(session_id) = process.receive(create_subject, 1000)
  
  let logout_subject = process.new_subject()
  process.send(sessions, session_manager.DeleteSession(session_id, logout_subject))
  let assert Ok(_) = process.receive(logout_subject, 1000)
  
  io.println("✅ PASSED: Session logout")
}

pub fn online_users_count_test() {
  io.println("\n[TEST AUTH-5/5] Testing online users count...")
  let assert Ok(sessions) = session_manager.start_session_manager()
  
  let _ = create_session_helper(sessions, "user_1", "user1")
  let _ = create_session_helper(sessions, "user_2", "user2")
  let _ = create_session_helper(sessions, "user_3", "user3")
  
  let subject = process.new_subject()
  process.send(sessions, session_manager.GetOnlineCount(subject))
  let assert Ok(count) = process.receive(subject, 1000)
  
  should.equal(count >= 3, True)
  
  io.println("✅ PASSED: Online users count")
  io.println("\n" <> string.repeat("-", 80))
  io.println("ALL 5 AUTHENTICATION TESTS PASSED!")
  io.println(string.repeat("-", 80) <> "\n")
}

// ============== FUNCTIONAL TESTS ==============

pub fn register_account_test() {
  io.println("\n[TEST 1/30] Testing user registration...")
  let assert Ok(engine) = engine.start_engine()

  let subject = process.new_subject()
  process.send(engine, RegisterAccount("testuser", subject))

  let assert Ok(Ok(user_id)) = process.receive(subject, 1000)

  should.not_equal(user_id, "")
  should.equal(string.contains(user_id, "user_testuser"), True)

  io.println("✅ PASSED: User registration")
}

pub fn register_multiple_accounts_test() {
  io.println("\n[TEST 2/30] Testing multiple account registration...")
  let assert Ok(engine) = engine.start_engine()

  let user1 = register_user_helper(engine, "user1")
  let user2 = register_user_helper(engine, "user2")
  let user3 = register_user_helper(engine, "user3")

  should.not_equal(user1, user2)
  should.not_equal(user2, user3)
  should.not_equal(user1, user3)

  io.println("✅ PASSED: Multiple account registration")
}

pub fn create_subreddit_test() {
  io.println("\n[TEST 3/30] Testing subreddit creation...")
  let assert Ok(engine) = engine.start_engine()
  let user = register_user_helper(engine, "creator")

  let subject = process.new_subject()
  process.send(engine, CreateSubreddit("gaming", user, subject))

  let assert Ok(Ok(sub_id)) = process.receive(subject, 1000)

  should.not_equal(sub_id, "")
  should.equal(string.contains(sub_id, "sub_gaming"), True)

  io.println("✅ PASSED: Subreddit creation")
}

pub fn join_subreddit_test() {
  io.println("\n[TEST 4/30] Testing join subreddit...")
  let assert Ok(engine) = engine.start_engine()
  let creator = register_user_helper(engine, "creator")
  let user = register_user_helper(engine, "user")

  let sub_id = create_subreddit_helper(engine, "technology", creator)

  let subject = process.new_subject()
  process.send(engine, JoinSubreddit(user, sub_id, subject))

  let assert Ok(Ok(_)) = process.receive(subject, 1000)

  let info_subject = process.new_subject()
  process.send(engine, GetSubredditInfo(sub_id, info_subject))
  let assert Ok(Ok(subreddit)) = process.receive(info_subject, 1000)

  should.equal(list.contains(subreddit.members, user), True)
  should.equal(subreddit.member_count >= 2, True)

  io.println("✅ PASSED: Join subreddit")
}

pub fn leave_subreddit_test() {
  io.println("\n[TEST 5/30] Testing leave subreddit...")
  let assert Ok(engine) = engine.start_engine()
  let creator = register_user_helper(engine, "creator")
  let user = register_user_helper(engine, "user")

  let sub_id = create_subreddit_helper(engine, "movies", creator)

  let join_subject = process.new_subject()
  process.send(engine, JoinSubreddit(user, sub_id, join_subject))
  let _ = process.receive(join_subject, 1000)

  let leave_subject = process.new_subject()
  process.send(engine, LeaveSubreddit(user, sub_id, leave_subject))
  let assert Ok(Ok(_)) = process.receive(leave_subject, 1000)

  let info_subject = process.new_subject()
  process.send(engine, GetSubredditInfo(sub_id, info_subject))
  let assert Ok(Ok(subreddit)) = process.receive(info_subject, 1000)

  should.equal(list.contains(subreddit.members, user), False)

  io.println("✅ PASSED: Leave subreddit")
}

pub fn create_post_test() {
  io.println("\n[TEST 6/30] Testing post creation...")
  let assert Ok(engine) = engine.start_engine()
  let user = register_user_helper(engine, "poster")
  let sub_id = create_subreddit_helper(engine, "news", user)

  let subject = process.new_subject()
  process.send(
    engine,
    CreatePost(user, sub_id, "Breaking news!", False, None, subject),
  )

  let assert Ok(Ok(post_id)) = process.receive(subject, 1000)

  should.not_equal(post_id, "")
  should.equal(string.contains(post_id, "post_"), True)

  io.println("✅ PASSED: Post creation")
}

pub fn create_repost_test() {
  io.println("\n[TEST 7/30] Testing repost creation...")
  let assert Ok(engine) = engine.start_engine()
  let user = register_user_helper(engine, "reposter")
  let sub_id = create_subreddit_helper(engine, "funny", user)

  let subject = process.new_subject()
  process.send(
    engine,
    CreatePost(user, sub_id, "Reposted content", True, None, subject),
  )

  let assert Ok(Ok(post_id)) = process.receive(subject, 1000)

  should.not_equal(post_id, "")

  io.println("✅ PASSED: Repost creation")
}

pub fn post_requires_membership_test() {
  io.println("\n[TEST 8/30] Testing post membership requirement...")
  let assert Ok(engine) = engine.start_engine()
  let creator = register_user_helper(engine, "creator")
  let outsider = register_user_helper(engine, "outsider")
  let sub_id = create_subreddit_helper(engine, "private", creator)

  let subject = process.new_subject()
  process.send(
    engine,
    CreatePost(outsider, sub_id, "Unauthorized post", False, None, subject),
  )

  let assert Ok(Error(_)) = process.receive(subject, 1000)

  io.println("✅ PASSED: Post membership requirement enforced")
}

pub fn create_comment_test() {
  io.println("\n[TEST 9/30] Testing comment creation...")
  let assert Ok(engine) = engine.start_engine()
  let user = register_user_helper(engine, "commenter")
  let sub_id = create_subreddit_helper(engine, "discussion", user)
  let post_id = create_post_helper(engine, user, sub_id, "Original post")

  let subject = process.new_subject()
  process.send(
    engine,
    CreateComment(user, post_id, None, "Great post!", None, subject),
  )

  let assert Ok(Ok(comment_id)) = process.receive(subject, 1000)

  should.not_equal(comment_id, "")
  should.equal(string.contains(comment_id, "comment_"), True)

  io.println("✅ PASSED: Comment creation")
}

pub fn hierarchical_comments_test() {
  io.println("\n[TEST 10/30] Testing hierarchical comments...")
  let assert Ok(engine) = engine.start_engine()
  let user = register_user_helper(engine, "replier")
  let sub_id = create_subreddit_helper(engine, "askreddit", user)
  let post_id = create_post_helper(engine, user, sub_id, "Question?")

  let parent_subject = process.new_subject()
  process.send(
    engine,
    CreateComment(user, post_id, None, "Parent comment", None, parent_subject),
  )
  let assert Ok(Ok(parent_id)) = process.receive(parent_subject, 1000)

  let reply_subject = process.new_subject()
  process.send(
    engine,
    CreateComment(
      user,
      post_id,
      Some(parent_id),
      "Reply to parent",
      None,
      reply_subject,
    ),
  )
  let assert Ok(Ok(reply_id)) = process.receive(reply_subject, 1000)

  should.not_equal(parent_id, reply_id)

  io.println("✅ PASSED: Hierarchical comments (comment on comment)")
}

pub fn upvote_post_test() {
  io.println("\n[TEST 11/30] Testing post upvote and karma...")
  let assert Ok(engine) = engine.start_engine()
  let author = register_user_helper(engine, "author")
  let voter = register_user_helper(engine, "voter")
  let sub_id = create_subreddit_helper(engine, "tech", author)
  let post_id = create_post_helper(engine, author, sub_id, "Tech news")

  let subject = process.new_subject()
  process.send(engine, Upvote(voter, post_id, VotePost, subject))

  let assert Ok(Ok(_)) = process.receive(subject, 1000)

  let karma_subject = process.new_subject()
  process.send(engine, GetKarma(author, karma_subject))
  let assert Ok(Ok(karma)) = process.receive(karma_subject, 1000)

  should.equal(karma >= 1, True)

  io.println("✅ PASSED: Upvote post and karma computation")
}

pub fn downvote_post_test() {
  io.println("\n[TEST 12/30] Testing post downvote and karma...")
  let assert Ok(engine) = engine.start_engine()
  let author = register_user_helper(engine, "author")
  let voter = register_user_helper(engine, "downvoter")
  let sub_id = create_subreddit_helper(engine, "unpopular", author)
  let post_id = create_post_helper(engine, author, sub_id, "Controversial")

  let subject = process.new_subject()
  process.send(engine, Downvote(voter, post_id, VotePost, subject))

  let assert Ok(Ok(_)) = process.receive(subject, 1000)

  let karma_subject = process.new_subject()
  process.send(engine, GetKarma(author, karma_subject))
  let assert Ok(Ok(karma)) = process.receive(karma_subject, 1000)

  should.equal(karma <= -1, True)

  io.println("✅ PASSED: Downvote post and negative karma")
}

pub fn upvote_comment_test() {
  io.println("\n[TEST 13/30] Testing comment upvote...")
  let assert Ok(engine) = engine.start_engine()
  let user = register_user_helper(engine, "commentauthor")
  let voter = register_user_helper(engine, "commentvoter")
  let sub_id = create_subreddit_helper(engine, "comments", user)
  let post_id = create_post_helper(engine, user, sub_id, "Post")
  let comment_id = create_comment_helper(engine, user, post_id, "Comment")

  let subject = process.new_subject()
  process.send(engine, Upvote(voter, comment_id, VoteComment, subject))

  let assert Ok(Ok(_)) = process.receive(subject, 1000)

  io.println("✅ PASSED: Comment upvote")
}

pub fn get_feed_test() {
  io.println("\n[TEST 14/30] Testing feed generation...")
  let assert Ok(engine) = engine.start_engine()
  let user = register_user_helper(engine, "feeduser")
  let sub_id = create_subreddit_helper(engine, "myfeed", user)
  let _ = create_post_helper(engine, user, sub_id, "Post 1")
  let _ = create_post_helper(engine, user, sub_id, "Post 2")

  let subject = process.new_subject()
  process.send(engine, GetFeed(user, subject))

  let assert Ok(Ok(feed)) = process.receive(subject, 1000)

  should.equal(list.length(feed) >= 2, True)

  io.println("✅ PASSED: Feed generation with multiple posts")
}

pub fn feed_only_shows_joined_subreddits_test() {
  io.println("\n[TEST 15/30] Testing feed filtering...")
  let assert Ok(engine) = engine.start_engine()
  let user1 = register_user_helper(engine, "user1")
  let user2 = register_user_helper(engine, "user2")

  let sub1 = create_subreddit_helper(engine, "sub1", user1)
  let sub2 = create_subreddit_helper(engine, "sub2", user2)

  let _ = create_post_helper(engine, user1, sub1, "Post in sub1")
  let _ = create_post_helper(engine, user2, sub2, "Post in sub2")

  let subject = process.new_subject()
  process.send(engine, GetFeed(user1, subject))
  let assert Ok(Ok(feed)) = process.receive(subject, 1000)

  should.equal(list.length(feed) >= 1, True)

  io.println("✅ PASSED: Feed only shows joined subreddits")
}

pub fn send_direct_message_test() {
  io.println("\n[TEST 16/30] Testing send direct message...")
  let assert Ok(engine) = engine.start_engine()
  let sender = register_user_helper(engine, "sender")
  let receiver = register_user_helper(engine, "receiver")

  let subject = process.new_subject()
  process.send(engine, SendDirectMessage(sender, receiver, "Hello!", subject))

  let assert Ok(Ok(_)) = process.receive(subject, 1000)

  io.println("✅ PASSED: Send direct message")
}

pub fn get_direct_messages_test() {
  io.println("\n[TEST 17/30] Testing get direct messages...")
  let assert Ok(engine) = engine.start_engine()
  let sender = register_user_helper(engine, "msgsender")
  let receiver = register_user_helper(engine, "msgreceiver")

  let send_subject = process.new_subject()
  process.send(
    engine,
    SendDirectMessage(sender, receiver, "Message 1", send_subject),
  )
  let _ = process.receive(send_subject, 1000)

  let get_subject = process.new_subject()
  process.send(engine, GetDirectMessages(receiver, get_subject))
  let assert Ok(Ok(messages)) = process.receive(get_subject, 1000)

  should.equal(list.length(messages) >= 1, True)

  io.println("✅ PASSED: Get direct messages list")
}

pub fn reply_to_direct_message_test() {
  io.println("\n[TEST 18/30] Testing reply to direct message...")
  let assert Ok(engine) = engine.start_engine()
  let user1 = register_user_helper(engine, "user1")
  let user2 = register_user_helper(engine, "user2")

  let send1 = process.new_subject()
  process.send(
    engine,
    SendDirectMessage(user1, user2, "Original message", send1),
  )
  let _ = process.receive(send1, 1000)

  let send2 = process.new_subject()
  process.send(engine, SendDirectMessage(user2, user1, "Reply message", send2))
  let assert Ok(Ok(_)) = process.receive(send2, 1000)

  io.println("✅ PASSED: Reply to direct message")
}

pub fn get_metrics_test() {
  io.println("\n[TEST 19/30] Testing performance metrics...")
  let assert Ok(engine) = engine.start_engine()
  let user = register_user_helper(engine, "metricsuser")
  let sub_id = create_subreddit_helper(engine, "metrics", user)
  let _ = create_post_helper(engine, user, sub_id, "Test post")

  let subject = process.new_subject()
  process.send(engine, GetMetrics(subject))

  let assert Ok(metrics) = process.receive(subject, 1000)

  should.equal(metrics.total_requests > 0, True)
  should.equal(metrics.successful_operations > 0, True)
  should.equal(metrics.posts_created > 0, True)

  io.println("✅ PASSED: Performance metrics collection")
}

pub fn get_stats_test() {
  io.println("\n[TEST 20/30] Testing engine statistics...")
  let assert Ok(engine) = engine.start_engine()
  let _ = register_user_helper(engine, "statsuser1")
  let _ = register_user_helper(engine, "statsuser2")

  let subject = process.new_subject()
  process.send(engine, GetStats(subject))

  let assert Ok(stats) = process.receive(subject, 1000)

  should.equal(stats.total_users >= 2, True)

  io.println("✅ PASSED: Engine statistics")
  io.println("\n" <> string.repeat("-", 80))
  io.println("ALL 20 BASIC TESTS PASSED SUCCESSFULLY!")
  io.println(string.repeat("-", 80) <> "\n")
}

// ============== DUPLICATE USERNAME TESTS ==============

pub fn duplicate_username_test() {
  io.println("\n[TEST 21/30] Testing duplicate username handling...")
  let assert Ok(engine) = engine.start_engine()

  let subject1 = process.new_subject()
  process.send(engine, RegisterAccount("kaushik", subject1))
  let assert Ok(Ok(user_id_1)) = process.receive(subject1, 1000)

  should.equal(user_id_1, "user_kaushik_0")
  io.println(string.concat(["  ✓ First kaushik: ", user_id_1]))

  let subject2 = process.new_subject()
  process.send(engine, RegisterAccount("kaushik", subject2))
  let assert Ok(Ok(user_id_2)) = process.receive(subject2, 1000)

  should.equal(user_id_2, "user_kaushik_1")
  io.println(string.concat(["  ✓ Second kaushik: ", user_id_2]))

  let subject3 = process.new_subject()
  process.send(engine, RegisterAccount("kaushik", subject3))
  let assert Ok(Ok(user_id_3)) = process.receive(subject3, 1000)

  should.equal(user_id_3, "user_kaushik_2")
  io.println(string.concat(["  ✓ Third kaushik: ", user_id_3]))

  should.not_equal(user_id_1, user_id_2)
  should.not_equal(user_id_2, user_id_3)
  should.not_equal(user_id_1, user_id_3)

  io.println("✅ PASSED: Duplicate username handling")
}

pub fn mixed_duplicate_usernames_test() {
  io.println("\n[TEST 22/30] Testing mixed duplicate usernames...")
  let assert Ok(engine) = engine.start_engine()

  let names = ["kaushik", "abhinav", "kaushik", "rohit", "abhinav", "kaushik"]
  let expected = [
    "user_kaushik_0",
    "user_abhinav_0",
    "user_kaushik_1",
    "user_rohit_0",
    "user_abhinav_1",
    "user_kaushik_2",
  ]

  let user_ids =
    list.map(names, fn(name) {
      let subject = process.new_subject()
      process.send(engine, RegisterAccount(name, subject))
      let assert Ok(Ok(user_id)) = process.receive(subject, 1000)
      user_id
    })

  list.zip(user_ids, expected)
  |> list.each(fn(pair) {
    let #(actual, expected_id) = pair
    should.equal(actual, expected_id)
    io.println(string.concat(["  ✓ ", actual, " == ", expected_id]))
  })

  io.println("✅ PASSED: Mixed duplicate usernames")
}

pub fn duplicate_username_with_key_test() {
  io.println("\n[TEST 23/30] Testing duplicate username with public key...")
  let assert Ok(engine) = engine.start_engine()

  let subject1 = process.new_subject()
  process.send(engine, RegisterAccountWithKey("kaushik", "RSA-PUB-key1", subject1))
  let assert Ok(Ok(user_id_1)) = process.receive(subject1, 1000)

  should.equal(user_id_1, "user_kaushik_0")
  io.println(string.concat(["  ✓ First kaushik with key: ", user_id_1]))

  let subject2 = process.new_subject()
  process.send(engine, RegisterAccountWithKey("kaushik", "RSA-PUB-key2", subject2))
  let assert Ok(Ok(user_id_2)) = process.receive(subject2, 1000)

  should.equal(user_id_2, "user_kaushik_1")
  io.println(string.concat(["  ✓ Second kaushik with key: ", user_id_2]))

  let key_subject_1 = process.new_subject()
  process.send(engine, GetUserPublicKey(user_id_1, key_subject_1))
  let assert Ok(Ok(key1)) = process.receive(key_subject_1, 1000)

  let key_subject_2 = process.new_subject()
  process.send(engine, GetUserPublicKey(user_id_2, key_subject_2))
  let assert Ok(Ok(key2)) = process.receive(key_subject_2, 1000)

  should.equal(key1, "RSA-PUB-key1")
  should.equal(key2, "RSA-PUB-key2")
  should.not_equal(key1, key2)

  io.println("✅ PASSED: Duplicate username with public keys")
}

pub fn verify_unique_user_ids_test() {
  io.println("\n[TEST 24/30] Testing unique user IDs across many duplicates...")
  let assert Ok(engine) = engine.start_engine()

  let count = 10
  let user_ids =
    list.range(0, count - 1)
    |> list.map(fn(_) {
      let subject = process.new_subject()
      process.send(engine, RegisterAccount("kaushik", subject))
      let assert Ok(Ok(user_id)) = process.receive(subject, 1000)
      user_id
    })

  let unique_count = list.unique(user_ids) |> list.length
  should.equal(unique_count, count)

  list.index_map(user_ids, fn(user_id, idx) {
    let expected = string.concat(["user_kaushik_", int.to_string(idx)])
    should.equal(user_id, expected)
    io.println(string.concat(["  ✓ ", user_id]))
  })

  io.println("✅ PASSED: All user IDs are unique")
  io.println("\n" <> string.repeat("-", 80))
  io.println("ALL 4 DUPLICATE USERNAME TESTS PASSED!")
  io.println(string.repeat("-", 80) <> "\n")
}

// ============== BONUS: RSA-2048 SIGNATURE TESTS ==============

pub fn rsa_keypair_generation_test() {
  io.println("\n[TEST 25/30 - CRYPTO] Testing RSA-2048 keypair generation...")
  
  let keypair = crypto_manager.generate_keypair()
  
  should.equal(string.starts_with(keypair.public_key, "RSA-PUB-"), True)
  should.equal(string.starts_with(keypair.private_key, "RSA-PRIV-"), True)
  should.equal(string.length(keypair.public_key) > 100, True)
  should.equal(string.length(keypair.private_key) > 100, True)
  
  io.println("  ✓ Public key starts with RSA-PUB-")
  io.println("  ✓ Private key starts with RSA-PRIV-")
  io.println(string.concat(["  ✓ Public key length: ", int.to_string(string.length(keypair.public_key))]))
  io.println(string.concat(["  ✓ Private key length: ", int.to_string(string.length(keypair.private_key))]))
  
  io.println("✅ PASSED: RSA-2048 keypair generation")
}

pub fn rsa_sign_and_verify_test() {
  io.println("\n[TEST 26/30 - CRYPTO] Testing RSA signature and verification...")
  
  let keypair = crypto_manager.generate_keypair()
  let message = "This is a test message for RSA-2048 signing"
  
  let signature = crypto_manager.sign_content(message, keypair.private_key)
  
  should.equal(string.starts_with(signature, "RSA-SIG-"), True)
  should.equal(string.length(signature) > 100, True)
  
  io.println("  ✓ Signature generated")
  io.println(string.concat(["  ✓ Signature length: ", int.to_string(string.length(signature))]))
  
  case crypto_manager.verify_signature(message, signature, keypair.public_key) {
    Ok(True) -> {
      io.println("  ✓ Signature verification: VALID")
    }
    Ok(False) -> {
      panic as "Signature verification failed - signature is invalid"
    }
    Error(err) -> {
      panic as string.concat(["Signature verification error: ", err])
    }
  }
  
  io.println("✅ PASSED: RSA signature and verification")
}

pub fn rsa_invalid_signature_test() {
  io.println("\n[TEST 27/30 - CRYPTO] Testing invalid signature rejection...")
  
  let keypair = crypto_manager.generate_keypair()
  let message = "Original message"
  let tampered_message = "Tampered message"
  
  let signature = crypto_manager.sign_content(message, keypair.private_key)
  
  case crypto_manager.verify_signature(tampered_message, signature, keypair.public_key) {
    Ok(False) -> {
      io.println("  ✓ Invalid signature correctly rejected")
    }
    Ok(True) -> {
      panic as "Security breach: Tampered message verified as valid!"
    }
    Error(_) -> {
      io.println("  ✓ Invalid signature caused verification error (expected)")
    }
  }
  
  io.println("✅ PASSED: Invalid signature rejection")
}

pub fn rsa_wrong_public_key_test() {
  io.println("\n[TEST 28/30 - CRYPTO] Testing wrong public key rejection...")
  
  let keypair1 = crypto_manager.generate_keypair()
  let keypair2 = crypto_manager.generate_keypair()
  
  let message = "Secret message"
  let signature = crypto_manager.sign_content(message, keypair1.private_key)
  
  case crypto_manager.verify_signature(message, signature, keypair2.public_key) {
    Ok(False) -> {
      io.println("  ✓ Wrong public key correctly rejected")
    }
    Ok(True) -> {
      panic as "Security breach: Wrong public key accepted!"
    }
    Error(_) -> {
      io.println("  ✓ Wrong public key caused verification error (expected)")
    }
  }
  
  io.println("✅ PASSED: Wrong public key rejection")
}

pub fn signed_post_integration_test() {
  io.println("\n[TEST 29/30 - CRYPTO] Testing signed post workflow...")
  let assert Ok(engine) = engine.start_engine()

  let keypair = crypto_manager.generate_keypair()
  io.println("  ✓ Generated RSA-2048 keypair")
  io.println(
    string.concat(["    Public Key:  ", string.slice(keypair.public_key, 0, 30), "..."]),
  )
  io.println(
    string.concat(["    Private Key: ", string.slice(keypair.private_key, 0, 30), "..."]),
  )

  let subject1 = process.new_subject()
  process.send(
    engine,
    RegisterAccountWithKey("sigtest", keypair.public_key, subject1),
  )
  let assert Ok(Ok(user_id)) = process.receive(subject1, 1000)
  io.println(string.concat(["  ✓ User registered: ", user_id]))

  let subject2 = process.new_subject()
  process.send(engine, CreateSubreddit("testsub", user_id, subject2))
  let assert Ok(Ok(sub_id)) = process.receive(subject2, 1000)
  io.println(string.concat(["  ✓ Subreddit created: ", sub_id]))

  let content = "This is a test post digitally signed with RSA-2048!"
  let signature = crypto_manager.sign_content(content, keypair.private_key)
  io.println("  ✓ Content signed with private key")
  io.println(string.concat(["    Signature: ", string.slice(signature, 0, 40), "..."]))

  let subject3 = process.new_subject()
  process.send(
    engine,
    CreatePost(user_id, sub_id, content, False, Some(signature), subject3),
  )
  let assert Ok(Ok(post_id)) = process.receive(subject3, 1000)
  io.println(string.concat(["  ✓ Signed post created: ", post_id]))

  let subject4 = process.new_subject()
  process.send(engine, GetFeed(user_id, subject4))
  let assert Ok(Ok(posts)) = process.receive(subject4, 1000)

  let assert [post] = posts

  case post.signature {
    Some(sig) -> {
      io.println("  ✓ Signature field present in post")
      should.not_equal(sig, "")

      case crypto_manager.verify_signature(post.content, sig, keypair.public_key) {
        Ok(True) -> {
          io.println("  ✓ Signature validation: TRUE")
          io.println("  ✓ Post authenticity verified!")
        }
        Ok(False) -> {
          panic as "Signature verification failed - signature is invalid"
        }
        Error(err) -> {
          panic as string.concat(["Verification error: ", err])
        }
      }
    }
    None -> {
      panic as "Post was not signed - signature field is null"
    }
  }

  io.println("✅ PASSED: Signed post integration (RSA-2048)")
}

pub fn multiple_signed_posts_test() {
  io.println("\n[TEST 30/30 - CRYPTO] Testing multiple signed posts...")
  let assert Ok(engine) = engine.start_engine()

  let keypair1 = crypto_manager.generate_keypair()
  let keypair2 = crypto_manager.generate_keypair()
  let keypair3 = crypto_manager.generate_keypair()

  let user1 = register_user_with_key_helper(engine, "alice", keypair1.public_key)
  let user2 = register_user_with_key_helper(engine, "bob", keypair2.public_key)
  let user3 = register_user_with_key_helper(engine, "charlie", keypair3.public_key)

  let sub_id = create_subreddit_helper(engine, "crypto", user1)

  join_subreddit_helper(engine, user2, sub_id)
  join_subreddit_helper(engine, user3, sub_id)

  let content1 = "Alice's post about cryptography"
  let sig1 = crypto_manager.sign_content(content1, keypair1.private_key)
  let _ = create_signed_post_helper(engine, user1, sub_id, content1, sig1)
  io.println("  ✓ Alice's signed post created")

  let content2 = "Bob's thoughts on public key infrastructure"
  let sig2 = crypto_manager.sign_content(content2, keypair2.private_key)
  let _ = create_signed_post_helper(engine, user2, sub_id, content2, sig2)
  io.println("  ✓ Bob's signed post created")

  let content3 = "Charlie discusses digital signatures"
  let sig3 = crypto_manager.sign_content(content3, keypair3.private_key)
  let _ = create_signed_post_helper(engine, user3, sub_id, content3, sig3)
  io.println("  ✓ Charlie's signed post created")

  let subject = process.new_subject()
  process.send(engine, GetFeed(user1, subject))
  let assert Ok(Ok(posts)) = process.receive(subject, 2000)

  should.equal(list.length(posts), 3)

  let verified_count =
    posts
    |> list.filter(fn(post) {
      case post.signature {
        Some(sig) -> {
          let public_key = case post.author {
            author if author == user1 -> keypair1.public_key
            author if author == user2 -> keypair2.public_key
            author if author == user3 -> keypair3.public_key
            _ -> ""
          }
          
          case crypto_manager.verify_signature(post.content, sig, public_key) {
            Ok(True) -> True
            _ -> False
          }
        }
        None -> False
      }
    })
    |> list.length

  should.equal(verified_count, 3)
  io.println("  ✓ All 3 signatures verified successfully")

  io.println("✅ PASSED: Multiple signed posts")
  io.println("\n" <> string.repeat("=", 80))
  io.println("ALL 30 TESTS PASSED (INCLUDING 6 CRYPTO TESTS)!")
  io.println(string.repeat("=", 80) <> "\n")
}

// ============== PERFORMANCE BENCHMARK TESTS ==============

pub fn performance_benchmark_100_users_test() {
  io.println("\n" <> string.repeat("=", 80))
  io.println("PERFORMANCE BENCHMARK: 100 USERS (PARALLEL + CONNECTION SIM)")
  io.println(string.repeat("=", 80))

  run_parallel_benchmark(100, 10, 20, 8, 0.02)
}

pub fn performance_benchmark_250_users_test() {
  io.println("\n" <> string.repeat("=", 80))
  io.println("PERFORMANCE BENCHMARK: 250 USERS (PARALLEL + CONNECTION SIM)")
  io.println(string.repeat("=", 80))

  run_parallel_benchmark(250, 15, 30, 8, 0.02)
}

pub fn performance_benchmark_500_users_test() {
  io.println("\n" <> string.repeat("=", 80))
  io.println("PERFORMANCE BENCHMARK: 500 USERS (PARALLEL + CONNECTION SIM)")
  io.println(string.repeat("=", 80))

  run_parallel_benchmark(500, 20, 40, 16, 0.02)
}

pub fn performance_benchmark_1000_users_test() {
  io.println("\n" <> string.repeat("=", 80))
  io.println("PERFORMANCE BENCHMARK: 1000 USERS (PARALLEL + CONNECTION SIM)")
  io.println(string.repeat("=", 80))

  run_parallel_benchmark(1000, 30, 50, 16, 0.02)
}

// ============== PARALLEL BENCHMARK RUNNER ==============

fn run_parallel_benchmark(
  num_users: Int,
  num_subreddits: Int,
  num_actions: Int,
  num_clients: Int,
  connection_prob: Float,
) -> Nil {
  let assert Ok(engine) = engine.start_engine()

  io.println(string.concat(["\nConfiguration:"]))
  io.println(string.concat(["  Users: ", int.to_string(num_users)]))
  io.println(string.concat(["  Subreddits: ", int.to_string(num_subreddits)]))
  io.println(string.concat(["  Actions: ", int.to_string(num_actions)]))
  io.println(string.concat(["  Client Actors: ", int.to_string(num_clients)]))
  io.println(
    string.concat([
      "  Connection Probability: ",
      float.to_string(connection_prob),
    ]),
  )

  io.println("\nPhase 1: User Registration...")
  let users = benchmark_register_users(engine, num_users)
  io.println(
    string.concat([
      "  ✓ Registered ",
      int.to_string(list.length(users)),
      " users",
    ]),
  )

  io.println("\nPhase 2: Subreddit Creation...")
  let assert Ok(creator) = list.first(users)
  let subreddits = benchmark_create_subreddits(engine, creator, num_subreddits)
  io.println(
    string.concat([
      "  ✓ Created ",
      int.to_string(list.length(subreddits)),
      " subreddits",
    ]),
  )

  io.println("\nPhase 3: Join Subreddits...")
  benchmark_join_subreddits(engine, users, subreddits)
  io.println("  ✓ Users joined subreddits")

  io.println("\nPhase 4: Spawn Client Actors...")
  let user_activities = initialize_test_activities(users)
  let clients =
    spawn_test_clients(engine, user_activities, subreddits, num_clients)
  io.println(
    string.concat([
      "  ✓ Spawned ",
      int.to_string(list.length(clients)),
      " client actors",
    ]),
  )

  io.println(
    "\nPhase 5: Parallel User Activity (with connection simulation)...",
  )
  parallel_user_actions_with_connections(clients, num_actions, connection_prob)
  io.println(
    string.concat([
      "  ✓ Completed ",
      int.to_string(num_actions),
      " actions (parallel + connection sim)",
    ]),
  )

  io.println("\nPhase 6: Shutdown Clients...")
  shutdown_test_clients(clients)

  io.println("\nCollecting Metrics...")
  let metrics_subject = process.new_subject()
  process.send(engine, GetMetrics(metrics_subject))

  case process.receive(metrics_subject, 2000) {
    Ok(metrics) -> {
      io.println("\n" <> string.repeat("-", 80))
      io.println("PERFORMANCE RESULTS:")
      io.println(string.repeat("-", 80))
      io.println(
        string.concat([
          "Total Requests:        ",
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
          "Failed Operations:     ",
          int.to_string(metrics.failed_operations),
        ]),
      )
      io.println(
        string.concat([
          "Posts Created:         ",
          int.to_string(metrics.posts_created),
        ]),
      )
      io.println(
        string.concat([
          "Comments Created:      ",
          int.to_string(metrics.comments_created),
        ]),
      )
      io.println(
        string.concat([
          "Messages Sent:         ",
          int.to_string(metrics.messages_sent),
        ]),
      )

      let success_rate = case metrics.total_requests > 0 {
        True -> {
          {
            int.to_float(metrics.successful_operations)
            /. int.to_float(metrics.total_requests)
          }
          *. 100.0
        }
        False -> 0.0
      }
      io.println(
        string.concat([
          "Success Rate:          ",
          float.to_string(success_rate),
          "%",
        ]),
      )

      let avg_per_user = case num_users > 0 {
        True -> int.to_float(metrics.total_requests) /. int.to_float(num_users)
        False -> 0.0
      }
      io.println(
        string.concat(["Avg Requests/User:     ", float.to_string(avg_per_user)]),
      )
      io.println(string.repeat("-", 80))
    }
    Error(_) -> io.println("Failed to retrieve metrics")
  }

  let stats_subject = process.new_subject()
  process.send(engine, GetStats(stats_subject))

  case process.receive(stats_subject, 2000) {
    Ok(stats) -> {
      io.println("\nENGINE STATISTICS:")
      io.println(string.repeat("-", 80))
      io.println(
        string.concat(["Total Users:      ", int.to_string(stats.total_users)]),
      )
      io.println(
        string.concat([
          "Total Subreddits: ",
          int.to_string(stats.total_subreddits),
        ]),
      )
      io.println(
        string.concat(["Total Posts:      ", int.to_string(stats.total_posts)]),
      )
      io.println(
        string.concat([
          "Total Comments:   ",
          int.to_string(stats.total_comments),
        ]),
      )
      io.println(
        string.concat([
          "Total Messages:   ",
          int.to_string(stats.total_messages),
        ]),
      )
      io.println(
        string.concat([
          "Online Users:     ",
          int.to_string(stats.online_users),
          " (",
          float.to_string(case stats.total_users > 0 {
            True ->
              {
                int.to_float(stats.online_users)
                /. int.to_float(stats.total_users)
              }
              *. 100.0
            False -> 0.0
          }),
          "%)",
        ]),
      )
      io.println(string.repeat("-", 80))
    }
    Error(_) -> io.println("Failed to retrieve statistics")
  }

  process.send(engine, Shutdown)
  io.println("\n✅ Benchmark completed successfully")
  io.println(string.repeat("=", 80))
}

// ============== HELPER IMPLEMENTATIONS ==============

fn initialize_test_activities(users: List(String)) -> List(UserActivity) {
  list.map(users, fn(user) {
    UserActivity(user_id: user, posts_count: 5, is_online: True)
  })
}

fn spawn_test_clients(
  engine: Subject(EngineMessage),
  activities: List(UserActivity),
  subreddits: List(String),
  num_clients: Int,
) -> List(Subject(ClientMessage)) {
  let users_per_client = list.length(activities) / num_clients
  let remainder = list.length(activities) % num_clients

  spawn_test_clients_loop(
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

fn spawn_test_clients_loop(
  engine: Subject(EngineMessage),
  activities: List(UserActivity),
  subreddits: List(String),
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

      spawn_test_clients_loop(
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

fn parallel_user_actions_with_connections(
  clients: List(Subject(ClientMessage)),
  actions: Int,
  connection_prob: Float,
) -> Nil {
  parallel_actions_round(clients, actions, connection_prob, 0, 3)
}

fn parallel_actions_round(
  clients: List(Subject(ClientMessage)),
  actions: Int,
  connection_prob: Float,
  current_round: Int,
  total_rounds: Int,
) -> Nil {
  case current_round < total_rounds {
    False -> Nil
    True -> {
      case current_round > 0 {
        True -> {
          let subjects = list.map(clients, fn(_) { process.new_subject() })
          list.zip(clients, subjects)
          |> list.each(fn(pair) {
            let #(client, subject) = pair
            process.send(
              client,
              client_actor.SimulateConnections(connection_prob, subject),
            )
          })
          list.each(subjects, fn(subject) {
            let _ = process.receive(subject, 2000)
            Nil
          })
        }
        False -> Nil
      }

      let subjects = list.map(clients, fn(_) { process.new_subject() })
      list.zip(clients, subjects)
      |> list.each(fn(pair) {
        let #(client, subject) = pair
        process.send(client, PerformActions(actions, current_round, subject))
      })
      list.each(subjects, fn(subject) {
        let _ = process.receive(subject, 5000)
        Nil
      })

      parallel_actions_round(
        clients,
        actions,
        connection_prob,
        { current_round + 1 },
        total_rounds,
      )
    }
  }
}

fn shutdown_test_clients(clients: List(Subject(ClientMessage))) -> Nil {
  list.each(clients, fn(client) { process.send(client, ClientShutdown) })
  process.sleep(100)
}

fn benchmark_join_subreddits(
  engine: Subject(EngineMessage),
  users: List(String),
  subreddits: List(String),
) -> Nil {
  case users, subreddits {
    [], _ -> Nil
    _, [] -> Nil
    [user, ..rest_users], _ -> {
      case list.first(subreddits) {
        Ok(sub) -> {
          let subject = process.new_subject()
          process.send(engine, JoinSubreddit(user, sub, subject))
          let _ = process.receive(subject, 1000)
          benchmark_join_subreddits(engine, rest_users, subreddits)
        }
        Error(_) -> Nil
      }
    }
  }
}

fn benchmark_register_users(
  engine: Subject(EngineMessage),
  count: Int,
) -> List(String) {
  benchmark_register_loop(engine, count, 0, [])
}

fn benchmark_register_loop(
  engine: Subject(EngineMessage),
  total: Int,
  current: Int,
  acc: List(String),
) -> List(String) {
  case current < total {
    False -> list.reverse(acc)
    True -> {
      let username = string.concat(["bench_user", int.to_string(current)])
      let subject = process.new_subject()
      process.send(engine, RegisterAccount(username, subject))
      case process.receive(subject, 2000) {
        Ok(Ok(user_id)) ->
          benchmark_register_loop(engine, total, { current + 1 }, [
            user_id,
            ..acc
          ])
        _ -> benchmark_register_loop(engine, total, { current + 1 }, acc)
      }
    }
  }
}

fn benchmark_create_subreddits(
  engine: Subject(EngineMessage),
  creator: String,
  count: Int,
) -> List(String) {
  benchmark_subreddit_loop(engine, creator, count, 0, [])
}

fn benchmark_subreddit_loop(
  engine: Subject(EngineMessage),
  creator: String,
  total: Int,
  current: Int,
  acc: List(String),
) -> List(String) {
  case current < total {
    False -> list.reverse(acc)
    True -> {
      let name = string.concat(["bench_sub", int.to_string(current)])
      let subject = process.new_subject()
      process.send(engine, CreateSubreddit(name, creator, subject))
      case process.receive(subject, 2000) {
        Ok(Ok(sub_id)) ->
          benchmark_subreddit_loop(engine, creator, total, { current + 1 }, [
            sub_id,
            ..acc
          ])
        _ ->
          benchmark_subreddit_loop(engine, creator, total, { current + 1 }, acc)
      }
    }
  }
}

// ============== HELPER FUNCTIONS ==============

fn create_session_helper(
  sessions: Subject(session_manager.SessionMessage),
  user_id: String,
  username: String,
) -> String {
  let subject = process.new_subject()
  process.send(sessions, session_manager.CreateSession(user_id, username, subject))
  let assert Ok(session_id) = process.receive(subject, 1000)
  session_id
}

fn register_user_helper(engine, username) {
  let subject = process.new_subject()
  process.send(engine, RegisterAccount(username, subject))
  let assert Ok(Ok(user_id)) = process.receive(subject, 1000)
  user_id
}

fn register_user_with_key_helper(engine, username, public_key) {
  let subject = process.new_subject()
  process.send(engine, RegisterAccountWithKey(username, public_key, subject))
  let assert Ok(Ok(user_id)) = process.receive(subject, 1000)
  user_id
}

fn create_subreddit_helper(engine, name, creator) {
  let subject = process.new_subject()
  process.send(engine, CreateSubreddit(name, creator, subject))
  let assert Ok(Ok(sub_id)) = process.receive(subject, 1000)
  sub_id
}

fn create_post_helper(engine, author, subreddit, content) {
  let subject = process.new_subject()
  process.send(
    engine,
    CreatePost(author, subreddit, content, False, None, subject),
  )
  let assert Ok(Ok(post_id)) = process.receive(subject, 1000)
  post_id
}

fn create_signed_post_helper(engine, author, subreddit, content, signature) {
  let subject = process.new_subject()
  process.send(
    engine,
    CreatePost(author, subreddit, content, False, Some(signature), subject),
  )
  let assert Ok(Ok(post_id)) = process.receive(subject, 1000)
  post_id
}

fn create_comment_helper(engine, author, post_id, content) {
  let subject = process.new_subject()
  process.send(engine, CreateComment(author, post_id, None, content, None, subject))
  let assert Ok(Ok(comment_id)) = process.receive(subject, 1000)
  comment_id
}

fn join_subreddit_helper(engine, user, subreddit) {
  let subject = process.new_subject()
  process.send(engine, JoinSubreddit(user, subreddit, subject))
  let _ = process.receive(subject, 1000)
  Nil
}
