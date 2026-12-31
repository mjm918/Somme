// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'lsp.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$LspEvent {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is LspEvent);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'LspEvent()';
}


}

/// @nodoc
class $LspEventCopyWith<$Res>  {
$LspEventCopyWith(LspEvent _, $Res Function(LspEvent) __);
}


/// Adds pattern-matching-related methods to [LspEvent].
extension LspEventPatterns on LspEvent {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( LspEvent_Problems value)?  problems,TResult Function( LspEvent_Changed value)?  changed,TResult Function( LspEvent_Installed value)?  installed,required TResult orElse(),}){
final _that = this;
switch (_that) {
case LspEvent_Problems() when problems != null:
return problems(_that);case LspEvent_Changed() when changed != null:
return changed(_that);case LspEvent_Installed() when installed != null:
return installed(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( LspEvent_Problems value)  problems,required TResult Function( LspEvent_Changed value)  changed,required TResult Function( LspEvent_Installed value)  installed,}){
final _that = this;
switch (_that) {
case LspEvent_Problems():
return problems(_that);case LspEvent_Changed():
return changed(_that);case LspEvent_Installed():
return installed(_that);}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( LspEvent_Problems value)?  problems,TResult? Function( LspEvent_Changed value)?  changed,TResult? Function( LspEvent_Installed value)?  installed,}){
final _that = this;
switch (_that) {
case LspEvent_Problems() when problems != null:
return problems(_that);case LspEvent_Changed() when changed != null:
return changed(_that);case LspEvent_Installed() when installed != null:
return installed(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( int doc,  List<LspProblem> problems)?  problems,TResult Function()?  changed,TResult Function( String package)?  installed,required TResult orElse(),}) {final _that = this;
switch (_that) {
case LspEvent_Problems() when problems != null:
return problems(_that.doc,_that.problems);case LspEvent_Changed() when changed != null:
return changed();case LspEvent_Installed() when installed != null:
return installed(_that.package);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( int doc,  List<LspProblem> problems)  problems,required TResult Function()  changed,required TResult Function( String package)  installed,}) {final _that = this;
switch (_that) {
case LspEvent_Problems():
return problems(_that.doc,_that.problems);case LspEvent_Changed():
return changed();case LspEvent_Installed():
return installed(_that.package);}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( int doc,  List<LspProblem> problems)?  problems,TResult? Function()?  changed,TResult? Function( String package)?  installed,}) {final _that = this;
switch (_that) {
case LspEvent_Problems() when problems != null:
return problems(_that.doc,_that.problems);case LspEvent_Changed() when changed != null:
return changed();case LspEvent_Installed() when installed != null:
return installed(_that.package);case _:
  return null;

}
}

}

/// @nodoc


class LspEvent_Problems extends LspEvent {
  const LspEvent_Problems({required this.doc, required  List<LspProblem> problems}): _problems = problems,super._();
  

 final  int doc;
 final  List<LspProblem> _problems;
 List<LspProblem> get problems {
  if (_problems is EqualUnmodifiableListView) return _problems;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_problems);
}


/// Create a copy of LspEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$LspEvent_ProblemsCopyWith<LspEvent_Problems> get copyWith => _$LspEvent_ProblemsCopyWithImpl<LspEvent_Problems>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is LspEvent_Problems&&(identical(other.doc, doc) || other.doc == doc)&&const DeepCollectionEquality().equals(other._problems, _problems));
}


@override
int get hashCode => Object.hash(runtimeType,doc,const DeepCollectionEquality().hash(_problems));

@override
String toString() {
  return 'LspEvent.problems(doc: $doc, problems: $problems)';
}


}

/// @nodoc
abstract mixin class $LspEvent_ProblemsCopyWith<$Res> implements $LspEventCopyWith<$Res> {
  factory $LspEvent_ProblemsCopyWith(LspEvent_Problems value, $Res Function(LspEvent_Problems) _then) = _$LspEvent_ProblemsCopyWithImpl;
@useResult
$Res call({
 int doc, List<LspProblem> problems
});




}
/// @nodoc
class _$LspEvent_ProblemsCopyWithImpl<$Res>
    implements $LspEvent_ProblemsCopyWith<$Res> {
  _$LspEvent_ProblemsCopyWithImpl(this._self, this._then);

  final LspEvent_Problems _self;
  final $Res Function(LspEvent_Problems) _then;

/// Create a copy of LspEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? doc = null,Object? problems = null,}) {
  return _then(LspEvent_Problems(
doc: null == doc ? _self.doc : doc // ignore: cast_nullable_to_non_nullable
as int,problems: null == problems ? _self._problems : problems // ignore: cast_nullable_to_non_nullable
as List<LspProblem>,
  ));
}


}

/// @nodoc


class LspEvent_Changed extends LspEvent {
  const LspEvent_Changed(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is LspEvent_Changed);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'LspEvent.changed()';
}


}




/// @nodoc


class LspEvent_Installed extends LspEvent {
  const LspEvent_Installed({required this.package}): super._();
  

 final  String package;

/// Create a copy of LspEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$LspEvent_InstalledCopyWith<LspEvent_Installed> get copyWith => _$LspEvent_InstalledCopyWithImpl<LspEvent_Installed>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is LspEvent_Installed&&(identical(other.package, package) || other.package == package));
}


@override
int get hashCode => Object.hash(runtimeType,package);

@override
String toString() {
  return 'LspEvent.installed(package: $package)';
}


}

/// @nodoc
abstract mixin class $LspEvent_InstalledCopyWith<$Res> implements $LspEventCopyWith<$Res> {
  factory $LspEvent_InstalledCopyWith(LspEvent_Installed value, $Res Function(LspEvent_Installed) _then) = _$LspEvent_InstalledCopyWithImpl;
@useResult
$Res call({
 String package
});




}
/// @nodoc
class _$LspEvent_InstalledCopyWithImpl<$Res>
    implements $LspEvent_InstalledCopyWith<$Res> {
  _$LspEvent_InstalledCopyWithImpl(this._self, this._then);

  final LspEvent_Installed _self;
  final $Res Function(LspEvent_Installed) _then;

/// Create a copy of LspEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? package = null,}) {
  return _then(LspEvent_Installed(
package: null == package ? _self.package : package // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc
mixin _$LspHelp {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is LspHelp);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'LspHelp()';
}


}

/// @nodoc
class $LspHelpCopyWith<$Res>  {
$LspHelpCopyWith(LspHelp _, $Res Function(LspHelp) __);
}


/// Adds pattern-matching-related methods to [LspHelp].
extension LspHelpPatterns on LspHelp {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( LspHelp_Nothing value)?  nothing,TResult Function( LspHelp_Installable value)?  installable,TResult Function( LspHelp_Untrusted value)?  untrusted,TResult Function( LspHelp_Server value)?  server,required TResult orElse(),}){
final _that = this;
switch (_that) {
case LspHelp_Nothing() when nothing != null:
return nothing(_that);case LspHelp_Installable() when installable != null:
return installable(_that);case LspHelp_Untrusted() when untrusted != null:
return untrusted(_that);case LspHelp_Server() when server != null:
return server(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( LspHelp_Nothing value)  nothing,required TResult Function( LspHelp_Installable value)  installable,required TResult Function( LspHelp_Untrusted value)  untrusted,required TResult Function( LspHelp_Server value)  server,}){
final _that = this;
switch (_that) {
case LspHelp_Nothing():
return nothing(_that);case LspHelp_Installable():
return installable(_that);case LspHelp_Untrusted():
return untrusted(_that);case LspHelp_Server():
return server(_that);}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( LspHelp_Nothing value)?  nothing,TResult? Function( LspHelp_Installable value)?  installable,TResult? Function( LspHelp_Untrusted value)?  untrusted,TResult? Function( LspHelp_Server value)?  server,}){
final _that = this;
switch (_that) {
case LspHelp_Nothing() when nothing != null:
return nothing(_that);case LspHelp_Installable() when installable != null:
return installable(_that);case LspHelp_Untrusted() when untrusted != null:
return untrusted(_that);case LspHelp_Server() when server != null:
return server(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( String reason)?  nothing,TResult Function( String package,  String label,  String reason,  int? download)?  installable,TResult Function( String root,  String server)?  untrusted,TResult Function( int doc,  String server)?  server,required TResult orElse(),}) {final _that = this;
switch (_that) {
case LspHelp_Nothing() when nothing != null:
return nothing(_that.reason);case LspHelp_Installable() when installable != null:
return installable(_that.package,_that.label,_that.reason,_that.download);case LspHelp_Untrusted() when untrusted != null:
return untrusted(_that.root,_that.server);case LspHelp_Server() when server != null:
return server(_that.doc,_that.server);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( String reason)  nothing,required TResult Function( String package,  String label,  String reason,  int? download)  installable,required TResult Function( String root,  String server)  untrusted,required TResult Function( int doc,  String server)  server,}) {final _that = this;
switch (_that) {
case LspHelp_Nothing():
return nothing(_that.reason);case LspHelp_Installable():
return installable(_that.package,_that.label,_that.reason,_that.download);case LspHelp_Untrusted():
return untrusted(_that.root,_that.server);case LspHelp_Server():
return server(_that.doc,_that.server);}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( String reason)?  nothing,TResult? Function( String package,  String label,  String reason,  int? download)?  installable,TResult? Function( String root,  String server)?  untrusted,TResult? Function( int doc,  String server)?  server,}) {final _that = this;
switch (_that) {
case LspHelp_Nothing() when nothing != null:
return nothing(_that.reason);case LspHelp_Installable() when installable != null:
return installable(_that.package,_that.label,_that.reason,_that.download);case LspHelp_Untrusted() when untrusted != null:
return untrusted(_that.root,_that.server);case LspHelp_Server() when server != null:
return server(_that.doc,_that.server);case _:
  return null;

}
}

}

/// @nodoc


class LspHelp_Nothing extends LspHelp {
  const LspHelp_Nothing({required this.reason}): super._();
  

 final  String reason;

/// Create a copy of LspHelp
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$LspHelp_NothingCopyWith<LspHelp_Nothing> get copyWith => _$LspHelp_NothingCopyWithImpl<LspHelp_Nothing>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is LspHelp_Nothing&&(identical(other.reason, reason) || other.reason == reason));
}


@override
int get hashCode => Object.hash(runtimeType,reason);

@override
String toString() {
  return 'LspHelp.nothing(reason: $reason)';
}


}

/// @nodoc
abstract mixin class $LspHelp_NothingCopyWith<$Res> implements $LspHelpCopyWith<$Res> {
  factory $LspHelp_NothingCopyWith(LspHelp_Nothing value, $Res Function(LspHelp_Nothing) _then) = _$LspHelp_NothingCopyWithImpl;
@useResult
$Res call({
 String reason
});




}
/// @nodoc
class _$LspHelp_NothingCopyWithImpl<$Res>
    implements $LspHelp_NothingCopyWith<$Res> {
  _$LspHelp_NothingCopyWithImpl(this._self, this._then);

  final LspHelp_Nothing _self;
  final $Res Function(LspHelp_Nothing) _then;

/// Create a copy of LspHelp
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? reason = null,}) {
  return _then(LspHelp_Nothing(
reason: null == reason ? _self.reason : reason // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class LspHelp_Installable extends LspHelp {
  const LspHelp_Installable({required this.package, required this.label, required this.reason, this.download}): super._();
  

/// The name to install it by.
 final  String package;
/// What it helps with, like "JSON, HTML and CSS".
 final  String label;
 final  String reason;
/// The size of what is downloaded first, when that is still to get.
 final  int? download;

/// Create a copy of LspHelp
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$LspHelp_InstallableCopyWith<LspHelp_Installable> get copyWith => _$LspHelp_InstallableCopyWithImpl<LspHelp_Installable>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is LspHelp_Installable&&(identical(other.package, package) || other.package == package)&&(identical(other.label, label) || other.label == label)&&(identical(other.reason, reason) || other.reason == reason)&&(identical(other.download, download) || other.download == download));
}


@override
int get hashCode => Object.hash(runtimeType,package,label,reason,download);

@override
String toString() {
  return 'LspHelp.installable(package: $package, label: $label, reason: $reason, download: $download)';
}


}

/// @nodoc
abstract mixin class $LspHelp_InstallableCopyWith<$Res> implements $LspHelpCopyWith<$Res> {
  factory $LspHelp_InstallableCopyWith(LspHelp_Installable value, $Res Function(LspHelp_Installable) _then) = _$LspHelp_InstallableCopyWithImpl;
@useResult
$Res call({
 String package, String label, String reason, int? download
});




}
/// @nodoc
class _$LspHelp_InstallableCopyWithImpl<$Res>
    implements $LspHelp_InstallableCopyWith<$Res> {
  _$LspHelp_InstallableCopyWithImpl(this._self, this._then);

  final LspHelp_Installable _self;
  final $Res Function(LspHelp_Installable) _then;

/// Create a copy of LspHelp
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? package = null,Object? label = null,Object? reason = null,Object? download = freezed,}) {
  return _then(LspHelp_Installable(
package: null == package ? _self.package : package // ignore: cast_nullable_to_non_nullable
as String,label: null == label ? _self.label : label // ignore: cast_nullable_to_non_nullable
as String,reason: null == reason ? _self.reason : reason // ignore: cast_nullable_to_non_nullable
as String,download: freezed == download ? _self.download : download // ignore: cast_nullable_to_non_nullable
as int?,
  ));
}


}

/// @nodoc


class LspHelp_Untrusted extends LspHelp {
  const LspHelp_Untrusted({required this.root, required this.server}): super._();
  

 final  String root;
 final  String server;

/// Create a copy of LspHelp
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$LspHelp_UntrustedCopyWith<LspHelp_Untrusted> get copyWith => _$LspHelp_UntrustedCopyWithImpl<LspHelp_Untrusted>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is LspHelp_Untrusted&&(identical(other.root, root) || other.root == root)&&(identical(other.server, server) || other.server == server));
}


@override
int get hashCode => Object.hash(runtimeType,root,server);

@override
String toString() {
  return 'LspHelp.untrusted(root: $root, server: $server)';
}


}

/// @nodoc
abstract mixin class $LspHelp_UntrustedCopyWith<$Res> implements $LspHelpCopyWith<$Res> {
  factory $LspHelp_UntrustedCopyWith(LspHelp_Untrusted value, $Res Function(LspHelp_Untrusted) _then) = _$LspHelp_UntrustedCopyWithImpl;
@useResult
$Res call({
 String root, String server
});




}
/// @nodoc
class _$LspHelp_UntrustedCopyWithImpl<$Res>
    implements $LspHelp_UntrustedCopyWith<$Res> {
  _$LspHelp_UntrustedCopyWithImpl(this._self, this._then);

  final LspHelp_Untrusted _self;
  final $Res Function(LspHelp_Untrusted) _then;

/// Create a copy of LspHelp
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? root = null,Object? server = null,}) {
  return _then(LspHelp_Untrusted(
root: null == root ? _self.root : root // ignore: cast_nullable_to_non_nullable
as String,server: null == server ? _self.server : server // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class LspHelp_Server extends LspHelp {
  const LspHelp_Server({required this.doc, required this.server}): super._();
  

 final  int doc;
 final  String server;

/// Create a copy of LspHelp
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$LspHelp_ServerCopyWith<LspHelp_Server> get copyWith => _$LspHelp_ServerCopyWithImpl<LspHelp_Server>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is LspHelp_Server&&(identical(other.doc, doc) || other.doc == doc)&&(identical(other.server, server) || other.server == server));
}


@override
int get hashCode => Object.hash(runtimeType,doc,server);

@override
String toString() {
  return 'LspHelp.server(doc: $doc, server: $server)';
}


}

/// @nodoc
abstract mixin class $LspHelp_ServerCopyWith<$Res> implements $LspHelpCopyWith<$Res> {
  factory $LspHelp_ServerCopyWith(LspHelp_Server value, $Res Function(LspHelp_Server) _then) = _$LspHelp_ServerCopyWithImpl;
@useResult
$Res call({
 int doc, String server
});




}
/// @nodoc
class _$LspHelp_ServerCopyWithImpl<$Res>
    implements $LspHelp_ServerCopyWith<$Res> {
  _$LspHelp_ServerCopyWithImpl(this._self, this._then);

  final LspHelp_Server _self;
  final $Res Function(LspHelp_Server) _then;

/// Create a copy of LspHelp
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? doc = null,Object? server = null,}) {
  return _then(LspHelp_Server(
doc: null == doc ? _self.doc : doc // ignore: cast_nullable_to_non_nullable
as int,server: null == server ? _self.server : server // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc
mixin _$LspInstall {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is LspInstall);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'LspInstall()';
}


}

/// @nodoc
class $LspInstallCopyWith<$Res>  {
$LspInstallCopyWith(LspInstall _, $Res Function(LspInstall) __);
}


/// Adds pattern-matching-related methods to [LspInstall].
extension LspInstallPatterns on LspInstall {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( LspInstall_Idle value)?  idle,TResult Function( LspInstall_Node value)?  node,TResult Function( LspInstall_Npm value)?  npm,TResult Function( LspInstall_Failed value)?  failed,required TResult orElse(),}){
final _that = this;
switch (_that) {
case LspInstall_Idle() when idle != null:
return idle(_that);case LspInstall_Node() when node != null:
return node(_that);case LspInstall_Npm() when npm != null:
return npm(_that);case LspInstall_Failed() when failed != null:
return failed(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( LspInstall_Idle value)  idle,required TResult Function( LspInstall_Node value)  node,required TResult Function( LspInstall_Npm value)  npm,required TResult Function( LspInstall_Failed value)  failed,}){
final _that = this;
switch (_that) {
case LspInstall_Idle():
return idle(_that);case LspInstall_Node():
return node(_that);case LspInstall_Npm():
return npm(_that);case LspInstall_Failed():
return failed(_that);}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( LspInstall_Idle value)?  idle,TResult? Function( LspInstall_Node value)?  node,TResult? Function( LspInstall_Npm value)?  npm,TResult? Function( LspInstall_Failed value)?  failed,}){
final _that = this;
switch (_that) {
case LspInstall_Idle() when idle != null:
return idle(_that);case LspInstall_Node() when node != null:
return node(_that);case LspInstall_Npm() when npm != null:
return npm(_that);case LspInstall_Failed() when failed != null:
return failed(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function()?  idle,TResult Function( int done,  int total)?  node,TResult Function()?  npm,TResult Function( String reason)?  failed,required TResult orElse(),}) {final _that = this;
switch (_that) {
case LspInstall_Idle() when idle != null:
return idle();case LspInstall_Node() when node != null:
return node(_that.done,_that.total);case LspInstall_Npm() when npm != null:
return npm();case LspInstall_Failed() when failed != null:
return failed(_that.reason);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function()  idle,required TResult Function( int done,  int total)  node,required TResult Function()  npm,required TResult Function( String reason)  failed,}) {final _that = this;
switch (_that) {
case LspInstall_Idle():
return idle();case LspInstall_Node():
return node(_that.done,_that.total);case LspInstall_Npm():
return npm();case LspInstall_Failed():
return failed(_that.reason);}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function()?  idle,TResult? Function( int done,  int total)?  node,TResult? Function()?  npm,TResult? Function( String reason)?  failed,}) {final _that = this;
switch (_that) {
case LspInstall_Idle() when idle != null:
return idle();case LspInstall_Node() when node != null:
return node(_that.done,_that.total);case LspInstall_Npm() when npm != null:
return npm();case LspInstall_Failed() when failed != null:
return failed(_that.reason);case _:
  return null;

}
}

}

/// @nodoc


class LspInstall_Idle extends LspInstall {
  const LspInstall_Idle(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is LspInstall_Idle);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'LspInstall.idle()';
}


}




/// @nodoc


class LspInstall_Node extends LspInstall {
  const LspInstall_Node({required this.done, required this.total}): super._();
  

 final  int done;
 final  int total;

/// Create a copy of LspInstall
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$LspInstall_NodeCopyWith<LspInstall_Node> get copyWith => _$LspInstall_NodeCopyWithImpl<LspInstall_Node>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is LspInstall_Node&&(identical(other.done, done) || other.done == done)&&(identical(other.total, total) || other.total == total));
}


@override
int get hashCode => Object.hash(runtimeType,done,total);

@override
String toString() {
  return 'LspInstall.node(done: $done, total: $total)';
}


}

/// @nodoc
abstract mixin class $LspInstall_NodeCopyWith<$Res> implements $LspInstallCopyWith<$Res> {
  factory $LspInstall_NodeCopyWith(LspInstall_Node value, $Res Function(LspInstall_Node) _then) = _$LspInstall_NodeCopyWithImpl;
@useResult
$Res call({
 int done, int total
});




}
/// @nodoc
class _$LspInstall_NodeCopyWithImpl<$Res>
    implements $LspInstall_NodeCopyWith<$Res> {
  _$LspInstall_NodeCopyWithImpl(this._self, this._then);

  final LspInstall_Node _self;
  final $Res Function(LspInstall_Node) _then;

/// Create a copy of LspInstall
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? done = null,Object? total = null,}) {
  return _then(LspInstall_Node(
done: null == done ? _self.done : done // ignore: cast_nullable_to_non_nullable
as int,total: null == total ? _self.total : total // ignore: cast_nullable_to_non_nullable
as int,
  ));
}


}

/// @nodoc


class LspInstall_Npm extends LspInstall {
  const LspInstall_Npm(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is LspInstall_Npm);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'LspInstall.npm()';
}


}




/// @nodoc


class LspInstall_Failed extends LspInstall {
  const LspInstall_Failed({required this.reason}): super._();
  

 final  String reason;

/// Create a copy of LspInstall
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$LspInstall_FailedCopyWith<LspInstall_Failed> get copyWith => _$LspInstall_FailedCopyWithImpl<LspInstall_Failed>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is LspInstall_Failed&&(identical(other.reason, reason) || other.reason == reason));
}


@override
int get hashCode => Object.hash(runtimeType,reason);

@override
String toString() {
  return 'LspInstall.failed(reason: $reason)';
}


}

/// @nodoc
abstract mixin class $LspInstall_FailedCopyWith<$Res> implements $LspInstallCopyWith<$Res> {
  factory $LspInstall_FailedCopyWith(LspInstall_Failed value, $Res Function(LspInstall_Failed) _then) = _$LspInstall_FailedCopyWithImpl;
@useResult
$Res call({
 String reason
});




}
/// @nodoc
class _$LspInstall_FailedCopyWithImpl<$Res>
    implements $LspInstall_FailedCopyWith<$Res> {
  _$LspInstall_FailedCopyWithImpl(this._self, this._then);

  final LspInstall_Failed _self;
  final $Res Function(LspInstall_Failed) _then;

/// Create a copy of LspInstall
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? reason = null,}) {
  return _then(LspInstall_Failed(
reason: null == reason ? _self.reason : reason // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc
mixin _$LspStatus {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is LspStatus);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'LspStatus()';
}


}

/// @nodoc
class $LspStatusCopyWith<$Res>  {
$LspStatusCopyWith(LspStatus _, $Res Function(LspStatus) __);
}


/// Adds pattern-matching-related methods to [LspStatus].
extension LspStatusPatterns on LspStatus {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( LspStatus_Starting value)?  starting,TResult Function( LspStatus_Ready value)?  ready,TResult Function( LspStatus_Stopped value)?  stopped,required TResult orElse(),}){
final _that = this;
switch (_that) {
case LspStatus_Starting() when starting != null:
return starting(_that);case LspStatus_Ready() when ready != null:
return ready(_that);case LspStatus_Stopped() when stopped != null:
return stopped(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( LspStatus_Starting value)  starting,required TResult Function( LspStatus_Ready value)  ready,required TResult Function( LspStatus_Stopped value)  stopped,}){
final _that = this;
switch (_that) {
case LspStatus_Starting():
return starting(_that);case LspStatus_Ready():
return ready(_that);case LspStatus_Stopped():
return stopped(_that);}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( LspStatus_Starting value)?  starting,TResult? Function( LspStatus_Ready value)?  ready,TResult? Function( LspStatus_Stopped value)?  stopped,}){
final _that = this;
switch (_that) {
case LspStatus_Starting() when starting != null:
return starting(_that);case LspStatus_Ready() when ready != null:
return ready(_that);case LspStatus_Stopped() when stopped != null:
return stopped(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function()?  starting,TResult Function()?  ready,TResult Function( String reason)?  stopped,required TResult orElse(),}) {final _that = this;
switch (_that) {
case LspStatus_Starting() when starting != null:
return starting();case LspStatus_Ready() when ready != null:
return ready();case LspStatus_Stopped() when stopped != null:
return stopped(_that.reason);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function()  starting,required TResult Function()  ready,required TResult Function( String reason)  stopped,}) {final _that = this;
switch (_that) {
case LspStatus_Starting():
return starting();case LspStatus_Ready():
return ready();case LspStatus_Stopped():
return stopped(_that.reason);}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function()?  starting,TResult? Function()?  ready,TResult? Function( String reason)?  stopped,}) {final _that = this;
switch (_that) {
case LspStatus_Starting() when starting != null:
return starting();case LspStatus_Ready() when ready != null:
return ready();case LspStatus_Stopped() when stopped != null:
return stopped(_that.reason);case _:
  return null;

}
}

}

/// @nodoc


class LspStatus_Starting extends LspStatus {
  const LspStatus_Starting(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is LspStatus_Starting);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'LspStatus.starting()';
}


}




/// @nodoc


class LspStatus_Ready extends LspStatus {
  const LspStatus_Ready(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is LspStatus_Ready);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'LspStatus.ready()';
}


}




/// @nodoc


class LspStatus_Stopped extends LspStatus {
  const LspStatus_Stopped({required this.reason}): super._();
  

 final  String reason;

/// Create a copy of LspStatus
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$LspStatus_StoppedCopyWith<LspStatus_Stopped> get copyWith => _$LspStatus_StoppedCopyWithImpl<LspStatus_Stopped>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is LspStatus_Stopped&&(identical(other.reason, reason) || other.reason == reason));
}


@override
int get hashCode => Object.hash(runtimeType,reason);

@override
String toString() {
  return 'LspStatus.stopped(reason: $reason)';
}


}

/// @nodoc
abstract mixin class $LspStatus_StoppedCopyWith<$Res> implements $LspStatusCopyWith<$Res> {
  factory $LspStatus_StoppedCopyWith(LspStatus_Stopped value, $Res Function(LspStatus_Stopped) _then) = _$LspStatus_StoppedCopyWithImpl;
@useResult
$Res call({
 String reason
});




}
/// @nodoc
class _$LspStatus_StoppedCopyWithImpl<$Res>
    implements $LspStatus_StoppedCopyWith<$Res> {
  _$LspStatus_StoppedCopyWithImpl(this._self, this._then);

  final LspStatus_Stopped _self;
  final $Res Function(LspStatus_Stopped) _then;

/// Create a copy of LspStatus
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? reason = null,}) {
  return _then(LspStatus_Stopped(
reason: null == reason ? _self.reason : reason // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

// dart format on
