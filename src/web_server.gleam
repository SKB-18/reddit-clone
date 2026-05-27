import api_handler.{ApiContext}
import engine.{type EngineMessage}
import gleam/erlang/process.{type Subject}
import gleam/io
import gleam/string
import mist
import session_manager.{type SessionMessage}
import wisp
import wisp/wisp_mist


pub fn start_server(
  engine: Subject(EngineMessage),
  sessions: Subject(SessionMessage),
  port: Int,
) -> Result(Nil, String) {
  let context = ApiContext(engine: engine, sessions: sessions)

  let handler = fn(req) { api_handler.handle_request(req, context) }

  let secret_key_base = wisp.random_string(64)

  let assert Ok(_) =
    wisp_mist.handler(handler, secret_key_base)
    |> mist.new
    |> mist.port(port)
    |> mist.start

  io.println("✓ REST API server started on port " <> string.inspect(port))
  io.println("  Try: http://localhost:" <> string.inspect(port) <> "/api/stats")

  Ok(Nil)
}
