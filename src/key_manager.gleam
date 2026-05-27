import simplifile
import gleam/int
import gleam/list
import gleam/string

/// Save private key with index to local file (NEVER send to server!)
/// Format: username_0.pem, username_1.pem, etc.
pub fn save_private_key_indexed(username: String, index: Int, private_key: String) -> Result(Nil, String) {
  let filename = username <> "_" <> int.to_string(index) <> ".pem"
  
  case simplifile.write(filename, private_key) {
    Ok(_) -> Ok(Nil)
    Error(_) -> Error("Failed to save private key file")
  }
}

/// Load private key from indexed local file
pub fn load_private_key_indexed(username: String, index: Int) -> Result(String, String) {
  let filename = username <> "_" <> int.to_string(index) <> ".pem"
  
  case simplifile.read(filename) {
    Ok(content) -> Ok(string.trim(content))
    Error(_) -> Error("Private key file not found: " <> filename <> "\nPlease register first to generate your keypair.")
  }
}

/// Check if private key file exists for specific index
pub fn has_private_key_indexed(username: String, index: Int) -> Bool {
  let filename = username <> "_" <> int.to_string(index) <> ".pem"
  
  case simplifile.read(filename) {
    Ok(_) -> True
    Error(_) -> False
  }
}

/// Get the next available index for a username
pub fn get_next_key_index(username: String) -> Int {
  get_next_index_loop(username, 0)
}

fn get_next_index_loop(username: String, index: Int) -> Int {
  case has_private_key_indexed(username, index) {
    False -> index
    True -> get_next_index_loop(username, index + 1)
  }
}

/// Delete private key file (for security cleanup)
pub fn delete_private_key_indexed(username: String, index: Int) -> Result(Nil, String) {
  let filename = username <> "_" <> int.to_string(index) <> ".pem"
  
  case simplifile.delete(filename) {
    Ok(_) -> Ok(Nil)
    Error(_) -> Error("Failed to delete private key file")
  }
}

/// List all stored private key files in current directory
pub fn list_stored_keys() -> List(String) {
  case simplifile.read_directory(".") {
    Ok(files) -> {
      files
      |> list_filter(fn(file) { string.ends_with(file, ".pem") })
    }
    Error(_) -> []
  }
}

/// Get all key indices for a specific username
pub fn list_user_key_indices(username: String) -> List(Int) {
  list_indices_loop(username, 0, [])
}

fn list_indices_loop(username: String, index: Int, acc: List(Int)) -> List(Int) {
  case has_private_key_indexed(username, index) {
    False -> list.reverse(acc)
    True -> list_indices_loop(username, index + 1, [index, ..acc])
  }
}

// Helper functions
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
