# nano68k

[English (canonical)](../../README.md)

**もし1990年に、小さなm68k UNIXワークステーションで型・メモリ安全な言語と現代的なIDEが使えていたら。**

nano68kは、nano6809とTurboKuの次の世代を想像するFPGAワークステーションです。1989〜1993年頃のNeXT、Sun、Oberon、Pink/Taligentの時代を背景としつつ、現代の言語安全性と開発体験を取り入れます。特定の歴史的な機種を再現するのではなく、小規模なハードウェアで標準的なUNIXと自己完結型開発環境をどこまで実現できるかを探ります。

## 設計の原則

- 68030互換CPUとMMUを採用候補とし、まずGowin Educationで合成・配置配線できるか実測する。
- nano6809の周辺RTL、メモリアーキテクチャ、ICEを流用せず、CPU/MMUとNetBSDの要件を起点に新規設計する。
- NetBSD・X11の標準インターフェースを優先する。初期のXサーバはホスト上でもよい。最終的にTinyXをローカル動作させる。
- kuの6809版と言語仕様・テストを共有し、m68k/NetBSDバックエンドを追加する。
- ネイティブX11の独自TurboKu IDEを実現し、ホストPCなしで編集・コンパイル・テスト・デバッグ・実行できるようにする。
- 英語版を正本とし、日本語版は補助文書とする。

## 最終構成（設計目標）

| 項目 | 目標 |
|---|---|
| 最終ボード | Tang Console |
| CPU | 68030互換＋MMU |
| CPUクロック | 当面20 MHz、暫定目標50 MHz、挑戦目標64 MHz |
| RAM | 128 MiB（利用目標。搭載容量・規格はモジュール選定後に確認） |
| OS | NetBSD/m68k |
| GUI | TinyX、1280×720、8 bppパレット方式 |
| 開発環境 | 自己ホストkuコンパイラ＋TurboKu IDE |

128MiBは最終的な利用目標であり、16MiBは当時のワークステーションを意識したシステム全体の最小動作目標。コンパイラには人為的なメモリ制約を課さない。

## マイルストーン

| 段階 | ボード | CPU | 使用可能RAM | 到達目標 |
|---|---|---:|---:|---|
| M0 | Nano | 16 MHz | BSRAM | CPU/MMU合成・配置配線の成立性 |
| M1 | Nano | 20 MHz | 8 MiB | CPU/MMU・新規SDRAM検証 |
| M2 | Nano | 20 MHz | 8 MiB | 最小NetBSD・リモートX11 |
| M3 | Tang Console | 20 MHz（努力目標32 MHz） | 16/32 MiB | 外部RAM・安定したNetBSD |
| M4 | Tang Console | 40 MHz | 32/64 MiB | ローカルTinyX・ネイティブku |
| M5 | Tang Console | 50 MHz | 128 MiB | 自己完結したTurboKu IDE |
| M6 | Tang Console | 64 MHz | 128 MiB | 追加性能チューニング |

M1の周辺回路の仕様を決める前に、(1) CPUの選定、(2) NetBSDの移植方針の選定（virt68kなど既存プラットフォームへの準拠か、独自の移植か）を順に行う。

M3までは両ボードともCPUを約20 MHz（基準は20.25 MHz = 27 MHz×3/4）で動かし、機能の完成を優先する。
M1以降のタイミング判定では、クロック、リセット、I/O、クロック乗り換えを含む全パスを制約し、
違反がなく、CPUの最悪セットアップスラックが周期の10%以上あることを条件とする。
M4以降の周波数は暫定値とし、TG68Kを高速化するかどうかはM3の実測後に判断する。

8MiB上でのNetBSD起動が難しい場合は早期にTang Consoleへ移行する。各クロック、メモリ性能、メモリ容量プロファイルは実機検証に基づいて確定する。現在はNano 20Kを対象にCPU・MMUの検証を進めている。

## 詳細文書

- [Architecture（英語正本）](../architecture.md)
- [Roadmap & acceptance criteria（英語正本）](../roadmap.md)
- [M0 Issue原稿（英語主体・日本語要約）](../issues/0001-m0-feasibility.md)

第三者のRTLはまだ取り込んでいない。ライセンスと出典を確認した上で、GPL-3.0互換の方針を検討する。

[Tang Consoleの資源見積もり](../console.md)では、暫定的にMega 60Kを基準とする。
搭載モジュールは未確定。60K、138Kとも720pの画像全体はDDR3に置き、
FPGA内には走査線バッファを確保する。128 MiBはソフトウェアの試験範囲とする。
