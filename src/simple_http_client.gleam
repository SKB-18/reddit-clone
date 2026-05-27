import gleam/bit_array
import gleam/int
import gleam/list
import gleam/result
import gleam/string

// ============== TYPES ==============

pub type HttpMethod {
  GET
  POST
}

pub type HttpRequest {
  HttpRequest(
    method: HttpMethod,
    host: String,
    port: Int,
    path: String,
    headers: List(#(String, String)),
    body: String,
  )
}

pub type HttpResponse {
  HttpResponse(status: Int, headers: String, body: String)
}

pub type Socket

pub type SocketOption

// ============== FFI DECLARATIONS ==============

@external(erlang, "simple_http_client_ffi", "tcp_connect_wrapper")
fn tcp_connect(
  host: List(Int),
  port: Int,
  options: List(SocketOption),
) -> Result(Socket, String)

@external(erlang, "simple_http_client_ffi", "tcp_send_wrapper")
fn tcp_send(socket: Socket, data: BitArray) -> Result(Nil, String)

@external(erlang, "simple_http_client_ffi", "tcp_recv_wrapper")
fn tcp_recv(socket: Socket, length: Int, timeout: Int) -> Result(BitArray, String)

@external(erlang, "simple_http_client_ffi", "tcp_close_wrapper")
fn tcp_close(socket: Socket) -> Result(Nil, String)

@external(erlang, "simple_http_client_ffi", "binary_option")
fn binary_option() -> SocketOption

@external(erlang, "simple_http_client_ffi", "active_false")
fn active_false() -> SocketOption

// ============== PUBLIC API ==============

pub fn get(
  host: String,
  port: Int,
  path: String,
  headers: List(#(String, String)),
) -> Result(HttpResponse, String) {
  request(HttpRequest(
    method: GET,
    host: host,
    port: port,
    path: path,
    headers: headers,
    body: "",
  ))
}

pub fn post(
  host: String,
  port: Int,
  path: String,
  headers: List(#(String, String)),
  body: String,
) -> Result(HttpResponse, String) {
  request(HttpRequest(
    method: POST,
    host: host,
    port: port,
    path: path,
    headers: headers,
    body: body,
  ))
}

pub fn request(req: HttpRequest) -> Result(HttpResponse, String) {
  case connect_socket(req.host, req.port) {
    Ok(socket) -> {
      let http_request = build_http_request(req)
      case send_request(socket, http_request) {
        Ok(_) -> {
          case receive_response(socket) {
            Ok(response) -> {
              close_socket(socket)
              Ok(response)
            }
            Error(err) -> {
              close_socket(socket)
              Error(err)
            }
          }
        }
        Error(err) -> {
          close_socket(socket)
          Error(err)
        }
      }
    }
    Error(err) -> Error(err)
  }
}

// ============== SOCKET OPERATIONS ==============

fn connect_socket(host: String, port: Int) -> Result(Socket, String) {
  let host_charlist =
    string.to_utf_codepoints(host)
    |> list.map(string.utf_codepoint_to_int)
  tcp_connect(host_charlist, port, [binary_option(), active_false()])
}

fn send_request(socket: Socket, request: String) -> Result(Nil, String) {
  let request_bits = <<request:utf8>>
  tcp_send(socket, request_bits)
}

fn receive_response(socket: Socket) -> Result(HttpResponse, String) {
  case tcp_recv(socket, 0, 5000) {
    Ok(data) -> {
      case bit_array.to_string(data) {
        Ok(response_text) -> parse_http_response(response_text)
        Error(_) -> Error("Failed to decode response")
      }
    }
    Error(err) -> Error(err)
  }
}

fn close_socket(socket: Socket) -> Nil {
  let _ = tcp_close(socket)
  Nil
}

// ============== HTTP BUILDING ==============

fn build_http_request(req: HttpRequest) -> String {
  let method_str = case req.method {
    GET -> "GET"
    POST -> "POST"
  }

  let headers_str = build_headers(req.headers, req.body)

  string.concat([
    method_str,
    " ",
    req.path,
    " HTTP/1.1\r\n",
    "Host: ",
    req.host,
    "\r\n",
    headers_str,
    "\r\n",
    req.body,
  ])
}

fn build_headers(headers: List(#(String, String)), body: String) -> String {
  let content_length = case string.length(body) {
    0 -> []
    len -> [#("Content-Length", int.to_string(len))]
  }

  let all_headers = list.append(headers, content_length)

  list.map(all_headers, fn(header) {
    let #(key, value) = header
    string.concat([key, ": ", value, "\r\n"])
  })
  |> string.concat
}

// ============== HTTP PARSING ==============

fn parse_http_response(response: String) -> Result(HttpResponse, String) {
  case string.split_once(response, "\r\n\r\n") {
    Ok(#(headers_part, body_part)) -> {
      case parse_status_line(headers_part) {
        Ok(status) -> {
          Ok(HttpResponse(
            status: status,
            headers: headers_part,
            body: body_part,
          ))
        }
        Error(err) -> Error(err)
      }
    }
    Error(_) -> Error("Invalid HTTP response format")
  }
}

fn parse_status_line(headers: String) -> Result(Int, String) {
  case string.split(headers, "\r\n") {
    [status_line, ..] -> {
      case string.split(status_line, " ") {
        [_, status_code, ..] -> {
          int.parse(status_code)
          |> result.replace_error("Invalid status code")
        }
        _ -> Error("Invalid status line")
      }
    }
    _ -> Error("Empty response")
  }
}
