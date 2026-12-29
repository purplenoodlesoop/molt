{
  flutter,
  task,
  ...
}:
{
  plugin = flutter { src = ../.; };

  codegen = task {
    about = "Run freezed, whose output is committed";
    tools = [ flutter.sdk ];
    run = ''
      flutter pub get
      flutter pub run build_runner build
    '';
  };
}
