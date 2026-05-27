import erlang_crypto
import gleam/bit_array
import gleam/string

// ============== KEY GENERATION ==============

pub type KeyPair {
  KeyPair(public_key: String, private_key: String)
}

/// Generate RSA-2048 keypair using Erlang's public_key module
pub fn generate_keypair() -> KeyPair {
  // Generate RSA-2048 keypair
  let #(public_key, private_key) = erlang_crypto.generate_rsa_keypair()
  
  // Serialize to base64 strings for storage/transmission
  let public_key_str = erlang_crypto.public_key_to_string(public_key)
  let private_key_str = erlang_crypto.private_key_to_string(private_key)
  
  KeyPair(
    public_key: string.concat(["RSA-PUB-", public_key_str]),
    private_key: string.concat(["RSA-PRIV-", private_key_str]),
  )
}

// ============== SIGNATURE OPERATIONS ==============

/// Sign content with RSA private key
pub fn sign_content(content: String, private_key: String) -> String {
  // Remove prefix
  let clean_key = case string.starts_with(private_key, "RSA-PRIV-") {
    True -> string.drop_start(private_key, 9)
    False -> private_key
  }
  
  // Decode private key from base64
  case erlang_crypto.string_to_private_key(clean_key) {
    Ok(priv_key) -> {
      // Sign content with RSA-SHA256
      let content_bits = bit_array.from_string(content)
      let signature_bits = erlang_crypto.rsa_sign(content_bits, priv_key)
      
      // Return base64-encoded signature
      string.concat(["RSA-SIG-", bit_array.base64_encode(signature_bits, True)])
    }
    Error(_) -> {
      // Fallback if key decode fails
      "RSA-SIG-INVALID"
    }
  }
}

/// Verify RSA signature with public key
pub fn verify_signature(
  content: String,
  signature: String,
  public_key: String,
) -> Result(Bool, String) {
  // Remove prefixes
  let clean_sig = case string.starts_with(signature, "RSA-SIG-") {
    True -> string.drop_start(signature, 8)
    False -> signature
  }
  
  let clean_pub_key = case string.starts_with(public_key, "RSA-PUB-") {
    True -> string.drop_start(public_key, 8)
    False -> public_key
  }
  
  // Decode signature from base64
  case bit_array.base64_decode(clean_sig) {
    Ok(sig_bits) -> {
      // Decode public key
      case erlang_crypto.string_to_public_key(clean_pub_key) {
        Ok(pub_key) -> {
          // Verify RSA-SHA256 signature
          let content_bits = bit_array.from_string(content)
          let is_valid = erlang_crypto.rsa_verify(content_bits, sig_bits, pub_key)
          Ok(is_valid)
        }
        Error(err) -> Error(string.concat(["Invalid public key: ", err]))
      }
    }
    Error(_) -> Error("Invalid signature format")
  }
}

// ============== POST SIGNING HELPERS ==============

/// Create signature for a post
pub fn create_post_signature(
  post_content: String,
  author: String,
  private_key: String,
) -> String {
  let signable_data = string.concat([post_content, "|author:", author])
  sign_content(signable_data, private_key)
}

/// Verify post signature
pub fn verify_post_signature(
  post_content: String,
  author: String,
  signature: String,
  public_key: String,
) -> Result(Bool, String) {
  let signable_data = string.concat([post_content, "|author:", author])
  verify_signature(signable_data, signature, public_key)
}
