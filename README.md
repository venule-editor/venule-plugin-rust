# venule-rust

Rust for [Venule](https://github.com/venule-editor/venule).

```sh
ven plugin add venule-editor/venule-plugin-rust
```

It brings colours for Rust, rust-analyzer for completion, problems, formatting and jumping around, and these commands:

| Keys | What they do |
| --- | --- |
| `Space a k` | check the whole workspace with Clippy, also the files that are not open. `]d` goes to the next problem, `Space d` lists them, `Space o` shows Cargo's own words |
| `Space a c` | pick a Cargo command, add to it and run it, such as `add serde` or `run` |
| `Space a n` | new module: makes the file where it belongs and declares it in the one you are in. `pub` or `pub(crate)` can go before the name |
| `Space a j` | go from the code to its tests and back, or make a `mod tests` |
| `Space a h` | explain an error such as `E0502`. After a check it suggests the one on this line |
| `Space a f` | format, through rust-analyzer |

To run tests with `Space a t`, add [venule-plugin-test](https://github.com/venule-editor/venule-plugin-test). For snippets such as `impl` and `match` there is [venule-plugin-snippets](https://github.com/venule-editor/venule-plugin-snippets).

## Language server

```sh
rustup component add rust-analyzer rust-src
```

Do this even if there is a `rust-analyzer` already: rustup puts one into `~/.cargo/bin` that only works with the component. `Space l g` shows what the server says if it does not start. All packages of a workspace share one server.

When you save, rust-analyzer runs `cargo check`. For Clippy instead, put this into `~/.config/venule/config.toml`:

```toml
[plugins.venule-rust.servers.rust-analyzer]
settings = { rust-analyzer = { check = { command = "clippy" } } }
```

The compiler's problems need a Venule newer than 28 December 2026. In older ones only rust-analyzer's own stay visible.

## Settings

```toml
[plugins.venule-rust]
check = "clippy"        # what Space a k runs; "check" for cargo check
server = "off"          # without rust-analyzer
```

Shortcuts can be changed too, see [Plugins](https://github.com/venule-editor/venule/blob/main/docs/plugins.md#your-settings).

`cargo publish`, `yank`, `owner`, `login` and `logout` are not in the list of Cargo commands. `:! cargo publish` runs them.

## Work on it

```sh
ven plugin add ~/code/venule-plugin-rust     # links your folder
ven plugin test ~/code/venule-plugin-rust    # runs the tests, no Rust needed
```
