import 'package:flutter/widgets.dart';

import 'lucide_glyphs.dart';

/// One name per meaning. `tool/generate_lucide_icons.dart` writes
/// `lucide_glyphs.dart` from the names used here.
abstract final class AppIcons {
  /// Lucide has no direction flag, so the mirrored glyph is chosen.
  static IconData backOf(TextDirection direction) =>
      direction == TextDirection.rtl
      ? LucideGlyphs.arrowRight
      : LucideGlyphs.arrowLeft;

  static IconData forwardOf(TextDirection direction) =>
      direction == TextDirection.rtl
      ? LucideGlyphs.chevronLeft
      : LucideGlyphs.chevronRight;

  static IconData previousOf(TextDirection direction) =>
      direction == TextDirection.rtl
      ? LucideGlyphs.chevronRight
      : LucideGlyphs.chevronLeft;

  static IconData collapsePanelOf(TextDirection direction) =>
      direction == TextDirection.rtl
      ? LucideGlyphs.chevronRight
      : LucideGlyphs.chevronLeft;

  static IconData moveStartOf(TextDirection direction) => backOf(direction);

  static IconData moveEndOf(TextDirection direction) =>
      direction == TextDirection.rtl
      ? LucideGlyphs.arrowLeft
      : LucideGlyphs.arrowRight;

  static const IconData close = LucideGlyphs.x;
  static const IconData check = LucideGlyphs.check;
  static const IconData expand = LucideGlyphs.chevronDown;
  static const IconData collapse = LucideGlyphs.chevronUp;
  static const IconData linesAround = LucideGlyphs.unfoldVertical;
  static const IconData overflow = LucideGlyphs.ellipsisVertical;

  static const IconData connect = LucideGlyphs.power;
  static const IconData pause = LucideGlyphs.pause;
  static const IconData resume = LucideGlyphs.play;
  static const IconData stop = LucideGlyphs.circleStop;
  static const IconData download = LucideGlyphs.arrowDown;
  static const IconData upload = LucideGlyphs.arrowUp;

  static const IconData server = LucideGlyphs.server;
  static const IconData create = LucideGlyphs.plus;
  static const IconData addServer = LucideGlyphs.plus;
  static const IconData addGroup = LucideGlyphs.plus;
  static const IconData more = LucideGlyphs.ellipsisVertical;
  static const IconData subscription = LucideGlyphs.refreshCw;
  static const IconData subscriptionAddress = LucideGlyphs.link;
  static const IconData subscriptionReminders = LucideGlyphs.bellRing;
  static const IconData userAgent = LucideGlyphs.idCard;
  static const IconData refresh = LucideGlyphs.refreshCw;
  static const IconData support = LucideGlyphs.messageCircle;
  static const IconData supportTag = LucideGlyphs.tag;

  static const IconData listStandard = LucideGlyphs.rows2;
  static const IconData listCompact = LucideGlyphs.rows4;
  static const IconData pingBars = LucideGlyphs.chartNoAxesColumnIncreasing;
  static const IconData pingFigure = LucideGlyphs.hash;
  static const IconData pingMixed = LucideGlyphs.chartColumnIncreasing;
  static const IconData tintedFigure = LucideGlyphs.paintbrush;
  static const IconData serverAddress = LucideGlyphs.mapPin;
  static const IconData statusDot = LucideGlyphs.circleDot;
  static const IconData dividers = LucideGlyphs.separatorHorizontal;
  static const IconData activeCard = LucideGlyphs.pin;
  static const IconData jumpToActive = LucideGlyphs.locateFixed;

  static const IconData dragHandle = LucideGlyphs.gripVertical;
  static const IconData tileRemove = LucideGlyphs.minus;
  static const IconData tileResize = LucideGlyphs.moveHorizontal;
  static const IconData moveUp = LucideGlyphs.arrowUp;
  static const IconData moveDown = LucideGlyphs.arrowDown;
  static const IconData rename = LucideGlyphs.pencil;
  static const IconData textFields = LucideGlyphs.pencil;
  static const IconData copy = LucideGlyphs.copy;
  static const IconData exportConfig = LucideGlyphs.download;
  static const IconData share = LucideGlyphs.share2;
  static const IconData shareConnection = LucideGlyphs.link;
  static const IconData linkCommands = LucideGlyphs.link;
  static const IconData shareUsers = LucideGlyphs.users;
  static const IconData qrCode = LucideGlyphs.qrCode;
  static const IconData delete = LucideGlyphs.trash2;
  static const IconData textKey = LucideGlyphs.key;
  static const IconData file = LucideGlyphs.fileText;
  static const IconData picture = LucideGlyphs.image;
  static const IconData rotate = LucideGlyphs.rotateCw;
  static const IconData fromPhone = LucideGlyphs.smartphone;
  static const IconData devicePhone = LucideGlyphs.smartphone;
  static const IconData deviceComputer = LucideGlyphs.monitor;
  static const IconData paste = LucideGlyphs.clipboardPaste;

  static const IconData info = LucideGlyphs.info;
  static const IconData tip = LucideGlyphs.lightbulb;
  static const IconData important = LucideGlyphs.messageSquareWarning;
  static const IconData warning = LucideGlyphs.triangleAlert;
  static const IconData error = LucideGlyphs.circleAlert;
  static const IconData success = LucideGlyphs.circleCheck;

  static const IconData reconnect = LucideGlyphs.refreshCw;
  static const IconData nextServer = LucideGlyphs.arrowLeftRight;
  static const IconData liveUpdate = LucideGlyphs.pin;

  static const IconData measure = LucideGlyphs.gauge;
  static const IconData appMonitor = LucideGlyphs.gauge;
  static const IconData sortByAmount = LucideGlyphs.chartColumnIncreasing;
  static const IconData sortByRate = LucideGlyphs.gauge;
  static const IconData sortByName = LucideGlyphs.tag;
  static const IconData shareBars = LucideGlyphs.chartNoAxesColumnIncreasing;
  static const IconData speedFirst = LucideGlyphs.zap;
  static const IconData appsRunning = LucideGlyphs.activity;
  static const IconData appsQuiet = LucideGlyphs.pause;
  static const IconData activityDot = LucideGlyphs.circleDot;
  static const IconData unitsAuto = LucideGlyphs.wandSparkles;
  static const IconData unitsFixed = LucideGlyphs.hash;
  static const IconData diagnostics = LucideGlyphs.gauge;

  /// What the button does, not what the camera is doing now.
  static const IconData torchOn = LucideGlyphs.flashlight;
  static const IconData torchOff = LucideGlyphs.flashlightOff;

  static const IconData search = LucideGlyphs.search;

  static const IconData filter = LucideGlyphs.listFilter;
  static const IconData viewList = LucideGlyphs.list;
  static const IconData viewGrid = LucideGlyphs.layoutGrid;
  static const IconData privacy = LucideGlyphs.eyeOff;

  /// What the button does, not what the field shows.
  static const IconData reveal = LucideGlyphs.eye;
  static const IconData favorite = LucideGlyphs.star;

  static const IconData hide = LucideGlyphs.eyeOff;
  static const IconData location = LucideGlyphs.mapPin;
  static const IconData language = LucideGlyphs.languages;

  static const IconData settings = LucideGlyphs.settings;
  static const IconData appearance = LucideGlyphs.palette;
  static const IconData application = LucideGlyphs.monitorCog;
  static const IconData appBlock = LucideGlyphs.circleStop;
  static const IconData hotkeys = LucideGlyphs.keyboard;
  static const IconData haptics = LucideGlyphs.vibrate;
  static const IconData autostart = LucideGlyphs.logIn;
  static const IconData startMinimized = LucideGlyphs.arrowDownToLine;
  static const IconData closeToTray = LucideGlyphs.appWindow;
  static const IconData autoConnect = LucideGlyphs.plugZap;
  static const IconData quietNotification = LucideGlyphs.bellOff;
  static const IconData tunnelNotification = LucideGlyphs.bellRing;
  static const IconData notificationSpeed = LucideGlyphs.gauge;
  static const IconData notificationPing = LucideGlyphs.activity;
  static const IconData sessionTime = LucideGlyphs.history;
  static const IconData sshClient = LucideGlyphs.squareTerminal;
  static const IconData report = LucideGlyphs.fileSearch;
  static const IconData autoUpdate = LucideGlyphs.calendarSync;
  static const IconData blur = LucideGlyphs.blend;
  static const IconData fallback = LucideGlyphs.repeat2;
  static const IconData subnets = LucideGlyphs.network;
  static const IconData tunnelOnlyDns = LucideGlyphs.globeLock;
  static const IconData namesOnNetwork = LucideGlyphs.signpost;
  static const IconData lockScreen = LucideGlyphs.lockKeyhole;
  static const IconData noScreenshots = LucideGlyphs.cameraOff;
  static const IconData community = LucideGlyphs.users;
  static const IconData manualSetup = LucideGlyphs.slidersHorizontal;
  static const IconData remembered = LucideGlyphs.history;
  static const IconData namedList = LucideGlyphs.listChecks;
  static const IconData autoPick = LucideGlyphs.wandSparkles;
  static const IconData invisible = LucideGlyphs.ghost;
  static const IconData webRtc = LucideGlyphs.video;
  static const IconData connection = LucideGlyphs.wifi;
  static const IconData waitForNetwork = LucideGlyphs.clock;
  static const IconData dns = LucideGlyphs.globe;

  static const IconData site = LucideGlyphs.globe;

  static const IconData geoTables = LucideGlyphs.earth;
  static const IconData splitTunneling = LucideGlyphs.split;
  static const IconData appSplit = LucideGlyphs.blocks;
  static const IconData strictSplit = LucideGlyphs.shieldBan;
  static const IconData splitStrategyName = LucideGlyphs.tag;
  static const IconData splitStrategyAddress = LucideGlyphs.mapPin;
  static const IconData blockNewApps = LucideGlyphs.packageX;
  static const IconData blockedAppNotify = LucideGlyphs.bellRing;
  static const IconData group = LucideGlyphs.folder;
  static const IconData showInFolder = LucideGlyphs.folder;
  static const IconData programFolder = LucideGlyphs.folder;
  static const IconData killSwitch = LucideGlyphs.shieldOff;

  static const IconData dpiBypass = LucideGlyphs.shuffle;
  static const IconData trustedNetworks = LucideGlyphs.houseWifi;

  static const IconData transportWifi = LucideGlyphs.wifi;
  static const IconData transportWired = LucideGlyphs.cable;
  static const IconData transportMobile = LucideGlyphs.signal;
  static const IconData transportOther = LucideGlyphs.router;
  static const IconData logs = LucideGlyphs.scrollText;
  static const IconData tunnelConfig = LucideGlyphs.code;
  static const IconData backup = LucideGlyphs.archiveRestore;
  static const IconData webDav = LucideGlyphs.cloud;
  static const IconData about = LucideGlyphs.badgeInfo;
  static const IconData version = LucideGlyphs.tag;
  static const IconData service = LucideGlyphs.cpu;
  static const IconData tunnel = LucideGlyphs.shield;
  static const IconData licence = LucideGlyphs.fileBadge;
  static const IconData licences = LucideGlyphs.scale;
  static const IconData sourceCode = LucideGlyphs.code;
  static const IconData releaseNotes = LucideGlyphs.newspaper;
  static const IconData retracted = LucideGlyphs.octagonAlert;
  static const IconData protocol = LucideGlyphs.lock;
  static const IconData networkClosed = LucideGlyphs.lock;
  static const IconData networkOpen = LucideGlyphs.lockOpen;
  static const IconData customPalette = LucideGlyphs.pipette;
  static const IconData paletteAdd = LucideGlyphs.plus;
  static const IconData paletteRemove = LucideGlyphs.minus;
  static const IconData paletteShuffle = LucideGlyphs.refreshCw;
  static const IconData homeScreen = LucideGlyphs.house;

  static const IconData security = LucideGlyphs.shield;
  static const IconData transport = LucideGlyphs.arrowLeftRight;
  static const IconData install = LucideGlyphs.hardDrive;
  static const IconData deadline = LucideGlyphs.clock;
  static const IconData quota = LucideGlyphs.database;
  static const IconData quotaPeriod = LucideGlyphs.calendarSync;
  static const IconData sweepHour = LucideGlyphs.history;
  static const IconData rateLimit = LucideGlyphs.gauge;
  static const IconData sharedRateLimit = LucideGlyphs.users;
  static const IconData isolation = LucideGlyphs.eyeOff;

  static const IconData protocolSettings = LucideGlyphs.slidersVertical;
  static const IconData entrancePort = LucideGlyphs.doorOpen;
  static const IconData trafficCover = LucideGlyphs.activity;
  static const IconData rulesFromServer = LucideGlyphs.listFilter;
  static const IconData deviceRules = LucideGlyphs.listChecks;
  static const IconData chainExit = LucideGlyphs.route;
  static const IconData chainEntry = LucideGlyphs.waypoints;
  static const IconData issuedHost = LucideGlyphs.atSign;
  static const IconData serviceReach = LucideGlyphs.radar;
  static const IconData knock = LucideGlyphs.hand;
  static const IconData serverPatches = LucideGlyphs.wrench;
  static const IconData serverServices = LucideGlyphs.blocks;
  static const IconData serverMove = LucideGlyphs.truck;
  static const IconData secondEntrance = LucideGlyphs.copyPlus;
  static const IconData portRange = LucideGlyphs.moveHorizontal;
  static const IconData pingQuiet = LucideGlyphs.bellOff;
  static const IconData postQuantum = LucideGlyphs.atom;
  static const IconData probeResponder = LucideGlyphs.venetianMask;
  static const IconData tunnelResponder = LucideGlyphs.send;
  static const IconData warpExit = LucideGlyphs.cloud;
  static const IconData exitBan = LucideGlyphs.shieldBan;
  static const IconData antiscan = LucideGlyphs.radar;
  static const IconData innerNetwork = LucideGlyphs.network;

  /// Meanings, not drawings: the picture may be swapped without touching what is
  /// stored.
  static const IconData iconHome = LucideGlyphs.house;
  static const IconData iconWork = LucideGlyphs.briefcase;
  static const IconData iconCloud = LucideGlyphs.cloud;
  static const IconData iconFast = LucideGlyphs.zap;
  static const IconData backgroundWork = LucideGlyphs.plugZap;
  static const IconData iconPlay = LucideGlyphs.gamepad2;
  static const IconData iconMobile = LucideGlyphs.smartphone;
  static const IconData iconRocket = LucideGlyphs.rocket;
  static const IconData iconAnchor = LucideGlyphs.anchor;
  static const IconData iconCompass = LucideGlyphs.compass;
  static const IconData iconSatellite = LucideGlyphs.satellite;
  static const IconData iconStar = LucideGlyphs.star;
  static const IconData iconOffice = LucideGlyphs.building2;
  static const IconData iconStudy = LucideGlyphs.graduationCap;
  static const IconData iconBank = LucideGlyphs.landmark;
  static const IconData iconFamily = LucideGlyphs.users;
  static const IconData iconVideo = LucideGlyphs.clapperboard;
  static const IconData iconMusic = LucideGlyphs.music;
  static const IconData iconNews = LucideGlyphs.newspaper;
  static const IconData iconChat = LucideGlyphs.messageCircle;
  static const IconData iconStorage = LucideGlyphs.database;
  static const IconData iconNetwork = LucideGlyphs.wifi;
  static const IconData iconTravel = LucideGlyphs.plane;
  static const IconData iconNature = LucideGlyphs.trees;
  static const IconData iconNight = LucideGlyphs.moon;
  static const IconData iconDay = LucideGlyphs.sun;
  static const IconData iconFire = LucideGlyphs.flame;
  static const IconData iconFrost = LucideGlyphs.snowflake;
  static const IconData iconShopping = LucideGlyphs.shoppingCart;
  static const IconData iconMail = LucideGlyphs.mail;
  static const IconData iconCode = LucideGlyphs.code;
  static const IconData iconFinance = LucideGlyphs.wallet;
  static const IconData iconLaptop = LucideGlyphs.laptop;
  static const IconData iconTablet = LucideGlyphs.tablet;
  static const IconData iconComputer = LucideGlyphs.pcCase;
  static const IconData iconTv = LucideGlyphs.tv;
  static const IconData iconConsole = LucideGlyphs.joystick;
  static const IconData iconWatch = LucideGlyphs.watch;
  static const IconData iconRouter = LucideGlyphs.router;
  static const IconData iconNas = LucideGlyphs.hardDrive;
  static const IconData iconPrinter = LucideGlyphs.printer;
  static const IconData iconCamera = LucideGlyphs.cctv;
  static const IconData iconSpeaker = LucideGlyphs.speaker;
  static const IconData iconHeadphones = LucideGlyphs.headphones;
  static const IconData iconLamp = LucideGlyphs.lightbulb;
  static const IconData iconCar = LucideGlyphs.car;
  static const IconData iconUser = LucideGlyphs.userRound;
  static const IconData iconChild = LucideGlyphs.baby;
  static const IconData iconPet = LucideGlyphs.pawPrint;
  static const IconData iconGuest = LucideGlyphs.handshake;
  static const IconData iconHeart = LucideGlyphs.heart;
  static const IconData iconRobot = LucideGlyphs.bot;
  static const IconData iconCoffee = LucideGlyphs.coffee;
  static const IconData iconSport = LucideGlyphs.dumbbell;
  static const IconData iconGift = LucideGlyphs.gift;
  static const IconData iconTrophy = LucideGlyphs.trophy;

  static const IconData quit = LucideGlyphs.logOut;
  static const IconData zoomIn = LucideGlyphs.plus;
  static const IconData zoomOut = LucideGlyphs.minus;
  static const IconData zoomReset = LucideGlyphs.monitor;
  static const IconData raise = LucideGlyphs.chevronUp;
  static const IconData lower = LucideGlyphs.chevronDown;

  static const IconData windowMinimize = LucideGlyphs.minus;
  static const IconData windowMaximize = LucideGlyphs.square;
  static const IconData windowRestore = LucideGlyphs.minimize2;
  static const IconData windowClose = LucideGlyphs.x;
  static const IconData renderer = LucideGlyphs.monitor;
  static const IconData restart = LucideGlyphs.refreshCw;
  static const IconData update = LucideGlyphs.download;

  static const IconData themeLight = LucideGlyphs.sun;
  static const IconData themeDark = LucideGlyphs.moon;
  static const IconData themeSystem = LucideGlyphs.monitor;

  static const IconData undo = LucideGlyphs.undo2;
  static const IconData stateDisconnected = LucideGlyphs.shieldOff;
  static const IconData stateConnected = LucideGlyphs.shield;
}

abstract final class AppIconSize {
  static const double sm = 16;
  static const double md = 20;
  static const double lg = 24;
}
