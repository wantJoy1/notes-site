#!/usr/bin/env nu

def resolve-cache-paths [] {
    let xdg_cache_home = $env.XDG_CACHE_HOME? | default ""
    let base_cache_directory = if ($xdg_cache_home | str starts-with "/") {
        $xdg_cache_home
    } else {
        "~/.cache" | path expand
    }
    let root_directory = $base_cache_directory | path join notes-site
    {
        cache_key_file: ($root_directory | path join quartz-cache-key)
        public: ($root_directory | path join public)
        quartz: ($root_directory | path join quartz)
        root: $root_directory
    }
}

def sync-quartz-cache [cache_paths: record] {
    let expected_cache_key = $env.NOTES_SITE_CACHE_KEY
    let current_cache_key = if ($cache_paths.cache_key_file | path type) == "file" {
        open --raw $cache_paths.cache_key_file | str trim
    } else {
        ""
    }
    let cache_is_fresh = ($current_cache_key == $expected_cache_key) and (($cache_paths.quartz | path type) == "dir")

    if not $cache_is_fresh {
        mkdir $cache_paths.root
        rm --recursive --force $cache_paths.cache_key_file
        rm --recursive --force $cache_paths.quartz
        ^cp --recursive --no-preserve=mode -- $env.NOTES_SITE_QUARTZ_SOURCE $cache_paths.quartz
        do {
            cd $cache_paths.quartz
            ^npm ci --include=dev --no-audit --no-fund
        }
        $expected_cache_key | save --force $cache_paths.cache_key_file
    }
}

def assert-published-notes-exist [output_directory: path] {
    let content_index_file = $output_directory | path join static contentIndex.json
    let published_slugs = if ($content_index_file | path type) == "file" {
        open $content_index_file | columns | where {|slug| $slug != "tags/index" }
    } else {
        []
    }
    if ($published_slugs | is-empty) {
        error make --unspanned {
            msg: "公開対象のノートが 0 件です。YAML frontmatter に `publish: true` を設定してください"
        }
    }
}

def assert-cloudflare-authenticated [] {
    let auth_status = (^cf auth whoami --json --quiet | from json)
    let is_authenticated = ($auth_status.authenticated? | default false) and ($auth_status.tokenValid? != false)
    if not $is_authenticated {
        error make --unspanned {
            msg: "Cloudflare に未認証です。`cf auth login` を実行するか `CLOUDFLARE_API_TOKEN` を設定してください"
        }
    }
}

def run-quartz-build [vault: path, cache_paths: record, --serve-port: int] {
    if ($vault | str trim | is-empty) {
        error make --unspanned {msg: "vault のディレクトリパスが空です"}
    }
    let resolved_vault = $vault | path expand
    if ($resolved_vault | path type) != "dir" {
        error make --unspanned {
            msg: $"vault ディレクトリが存在しません: ($resolved_vault)"
        }
    }
    if $serve_port != null and ($serve_port < 1 or $serve_port > 65535) {
        error make --unspanned {
            msg: $"ポート番号は 1〜65535 の範囲で指定してください: ($serve_port)"
        }
    }
    sync-quartz-cache $cache_paths
    let serve_arguments = if $serve_port != null {
        [
            "--serve"
            "--port" ($serve_port | into string)
        ]
    } else {
        []
    }
    do {
        cd $cache_paths.quartz
        (
            ^node ./quartz/bootstrap-cli.mjs build
            --config $env.NOTES_SITE_QUARTZ_CONFIG
            --directory $resolved_vault
            --output $cache_paths.public
            ...$serve_arguments
        )
    }
    if $serve_port == null {
        assert-published-notes-exist $cache_paths.public
    }
}

def deploy-static-assets [output_directory: path, --dry-run] {
    let resolved_output_directory = $output_directory | path expand
    let deploy_directory = (mktemp --directory)
    try {
        let deploy_config_file = $deploy_directory | path join cloudflare.config.ts
        ^cp --no-preserve=mode -- $env.NOTES_SITE_CLOUDFLARE_CONFIG $deploy_config_file
        let deploy_flags = if $dry_run { ["--dry-run"] } else { [] }
        do {
            cd $deploy_directory
            ^cf deploy $resolved_output_directory ...$deploy_flags
        }
    } finally {
        rm --recursive --force $deploy_directory
    }
}

# Quartz 5 と Cloudflare Workers Static Assets で Obsidian ノートを公開する。
def main [] {
    help main
}

# 公開対象ノートを静的サイトとしてビルドする。
def "main build" [
    --vault: path = "~/Documents/notes" # Obsidian vault のディレクトリパス
] {
    let cache_paths = (resolve-cache-paths)
    run-quartz-build $vault $cache_paths
}

# 公開対象ノートをビルドしてローカルプレビューサーバーを起動する。
def "main serve" [
    --vault: path = "~/Documents/notes" # Obsidian vault のディレクトリパス
    --port: int = 8080 # ローカルプレビューサーバーの TCP ポート（1-65535）
] {
    let cache_paths = (resolve-cache-paths)
    run-quartz-build $vault $cache_paths --serve-port $port
}

# 公開対象ノートをビルドして Cloudflare Workers へデプロイする。
def "main deploy" [
    --vault: path = "~/Documents/notes" # Obsidian vault のディレクトリパス
    --dry-run # アップロードせずにビルドとデプロイバンドルのみ検証する
] {
    if not $dry_run {
        assert-cloudflare-authenticated
    }
    let cache_paths = (resolve-cache-paths)
    run-quartz-build $vault $cache_paths
    deploy-static-assets $cache_paths.public --dry-run=$dry_run
}
