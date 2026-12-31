import "package:caffeine/caffeine.dart";
import "package:flutter/widgets.dart";
import "package:flutter_caffeine/flutter_caffeine.dart";
import "package:molt/molt.dart";

const _push = String.fromEnvironment("PUSH");
const _files = String.fromEnvironment("FILES");
const _eager = bool.fromEnvironment("EAGER");
const _watches = bool.fromEnvironment("WATCHES");

final _feed = updateFeed.overrideWith(
  Store.accum((_) => Feed(push: Uri.parse(_push), files: Uri.parse(_files))),
);

/// Android runs it without a window when another app brought a release while
/// this one was closed.
@pragma("vm:entry-point")
void updateUnseen() => installUnseen({_feed});

void main() => runApp(
  Caffeine(
    scopeFactory: (_) => Scope(
      overrides: {
        _feed,
        if (_watches) updateSisters.overrideWith(Store.accum((_) => true)),
        if (_eager)
          updateInstaller.overrideWith(Store.accum((_) => const _Unattended())),
        update,
      },
    ),
    child: const Notes(),
  ),
);

class _Unattended extends Installer {
  const _Unattended();

  @override
  Future<Duration?> idle() async => const Duration(hours: 1);
}

class Notes extends StatelessWidget {
  const Notes({super.key});

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => updateWanted(Caffeine.of(context)),
      child: Center(
        child: Text(switch (context.state(update)) {
          Current() => "up to date",
          Available(:final release) => "install ${release.version}",
          Fetching(:final progress) => "${(progress * 100).round()} %",
          Installing() => "installing",
          Failed(:final error) => "$error",
        }),
      ),
    ),
  );
}
