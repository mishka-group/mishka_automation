# What is in this download, and under which licence

Each folder holds the licence of one program or library in this download, as its makers wrote it.

| Folder | What | Licence |
|---|---|---|
| `mishka_runner` | the runner itself | Apache-2.0 |
| `erlang` | Erlang/OTP: the folder `erts-…` and `asn1`, `compiler`, `crypto`, `kernel`, `public_key`, `sasl`, `ssl` and `stdlib` under `lib` | Apache-2.0 |
| `asmjit` | built into Erlang's virtual machine | Zlib |
| `pcre2` | built into Erlang's virtual machine | BSD-3-Clause WITH PCRE2-exception |
| `ryu` | built into Erlang's virtual machine | Apache-2.0 or BSL-1.0 |
| `stl` | the part of Microsoft's STL that Erlang's copy of Ryu uses | Apache-2.0 WITH LLVM-exception |
| `zlib` | built into Erlang's virtual machine | Zlib |
| `zstd` | built into Erlang's virtual machine | BSD-3-Clause |
| `unicode` | the tables of characters in Erlang's `stdlib` and in Elixir | Unicode-3.0 |
| `elixir` | Elixir: `elixir`, `iex` and `logger` under `lib` | Apache-2.0 |
| the others | the package of that name under `lib` | the text says which |

Nothing else is built in. These come from the system the runner is started on: the C library, `libstdc++`, `libgcc`,
`libtinfo` and OpenSSL's `libcrypto`.
