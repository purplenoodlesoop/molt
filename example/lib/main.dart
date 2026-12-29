import "package:caffeine/caffeine.dart";
import "package:flutter/widgets.dart";
import "package:flutter_caffeine/flutter_caffeine.dart";
import "package:molt/molt.dart";

const _feed = String.fromEnvironment("FEED");
const _eager = bool.fromEnvironment("EAGER");

void main() => runApp(
  Caffeine(
    scopeFactory: (_) => Scope(
      overrides: {
        updateFeed.overrideWith(Store.accum((_) => Feed(Uri.parse(_feed)))),
        if (_eager) ...{
          updateUnattended.overrideWith(Store.accum((_) => () async => true)),
          updatePace.overrideWith(
            Store.accum(
              (_) => (
                look: const Duration(seconds: 2),
                ask: const Duration(milliseconds: 500),
              ),
            ),
          ),
        },
        update,
      },
    ),
    child: const Notes(),
  ),
);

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
