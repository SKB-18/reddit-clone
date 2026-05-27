//// FFI bindings to Erlang's public_key module for RSA operations

import gleam/bit_array

// ============== TYPE DEFINITIONS ==============

/// RSA public key (opaque Erlang record)
pub type RsaPublicKey

/// RSA private key (opaque Erlang record)
pub type RsaPrivateKey

// ============== KEY GENERATION ==============

/// Generate RSA-2048 keypair
@external(erlang, "erlang_crypto_ffi", "generate_rsa_keypair")
pub fn generate_rsa_keypair() -> #(RsaPublicKey, RsaPrivateKey)

// ============== SIGNING & VERIFICATION ==============

/// Sign message with RSA-SHA256
@external(erlang, "erlang_crypto_ffi", "rsa_sign")
pub fn rsa_sign(message: BitArray, private_key: RsaPrivateKey) -> BitArray

/// Verify RSA-SHA256 signature
@external(erlang, "erlang_crypto_ffi", "rsa_verify")
pub fn rsa_verify(
  message: BitArray,
  signature: BitArray,
  public_key: RsaPublicKey,
) -> Bool

// ============== KEY SERIALIZATION ==============

/// Convert public key to base64 string for storage/transmission
pub fn public_key_to_string(public_key: RsaPublicKey) -> String {
  let binary = term_to_binary(public_key)
  bit_array.base64_encode(binary, True)
}

/// Convert base64 string back to public key
pub fn string_to_public_key(encoded: String) -> Result(RsaPublicKey, String) {
  case bit_array.base64_decode(encoded) {
    Ok(binary) -> Ok(binary_to_term(binary))
    Error(_) -> Error("Invalid base64 encoding")
  }
}

/// Convert private key to base64 string
pub fn private_key_to_string(private_key: RsaPrivateKey) -> String {
  let binary = term_to_binary(private_key)
  bit_array.base64_encode(binary, True)
}

/// Convert base64 string back to private key
pub fn string_to_private_key(encoded: String) -> Result(RsaPrivateKey, String) {
  case bit_array.base64_decode(encoded) {
    Ok(binary) -> Ok(binary_to_term(binary))
    Error(_) -> Error("Invalid base64 encoding")
  }
}

// ============== ERLANG TERM SERIALIZATION ==============

@external(erlang, "erlang", "term_to_binary")
fn term_to_binary(term: a) -> BitArray

@external(erlang, "erlang", "binary_to_term")
fn binary_to_term(binary: BitArray) -> a
