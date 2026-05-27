import engine
import gleam/erlang/process
import gleam/io
import session_manager
import web_server

const banner = "
===============================================
   REDDIT CLONE - DISTRIBUTED ACTOR SYSTEM    
===============================================
"

pub fn main() {
  io.println(banner)
  io.println("Starting distributed actor system...")
  io.println("")
  
  // ============================================
  // ACTOR 1: Engine (Single source of truth)
  // ============================================
  io.println("Starting Engine Actor...")
  let assert Ok(engine_actor) = engine.start_engine()
  io.println("  ✓ Engine actor started")
  io.println("    • Manages all users, subreddits, posts, comments")
  io.println("    • Single source of truth for state")
  io.println("")
  
  // ============================================
  // ACTOR 2: Session Manager
  // ============================================
  io.println("Starting Session Manager Actor...")
  let assert Ok(session_manager_actor) = session_manager.start_session_manager()
  io.println("  ✓ Session manager actor started")
  io.println("    • Manages user authentication")
  io.println("    • Validates session tokens")
  io.println("")
  
  // ============================================
  // ACTOR 3+: Web Server (Multiple handlers)
  // ============================================
  io.println("Starting REST API Server...")
  let assert Ok(_) = web_server.start_server(engine_actor, session_manager_actor, 8080)
  io.println("    • Mist HTTP server handles concurrent requests")
  io.println("    • Multiple handler processes created automatically")
  io.println("")
  
  // ============================================
  // ARCHITECTURE SUMMARY
  // ============================================
  io.println("DISTRIBUTED ACTOR ARCHITECTURE:")
  io.println("  • Engine Actor:          1 instance  (state management)")
  io.println("  • Session Manager Actor: 1 instance  (authentication)")
  io.println("  • HTTP Handler Actors:   Multiple    (concurrent requests)")
  io.println("")
  io.println("All actors communicate via message passing (no shared state)")
  io.println("")
  
  io.println("===============================================")
  io.println("Server listening on: http://localhost:8080")
  io.println("Press Ctrl+C to stop")
  io.println("===============================================")
  io.println("")
  
  // Keep server running forever
  process.sleep_forever()
}
