-module(erlang_crypto_ffi).
-export([generate_rsa_keypair/0, rsa_sign/2, rsa_verify/3]).

%% Generate RSA-2048 keypair
%% crypto:generate_key returns {PublicKey, PrivateKey}
%% where PublicKey = [E, N] and PrivateKey = [E, N, D, P, Q, Exp1, Exp2, Coeff]
generate_rsa_keypair() ->
    %% Returns a tuple {[E, N], [E, N, D, P, Q, Exp1, Exp2, Coeff]}
    {PublicKey, PrivateKey} = crypto:generate_key(rsa, {2048, 65537}),
    
    %% Return as-is - already in the correct tuple format
    {PublicKey, PrivateKey}.

%% Sign message with RSA-SHA256
rsa_sign(Message, PrivateKey) ->
    %% PrivateKey is [E, N, D, P, Q, Exp1, Exp2, Coeff]
    crypto:sign(rsa, sha256, Message, PrivateKey).

%% Verify RSA-SHA256 signature
rsa_verify(Message, Signature, PublicKey) ->
    %% PublicKey is [E, N]
    crypto:verify(rsa, sha256, Message, Signature, PublicKey).
