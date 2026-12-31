// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'app.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$AppEvent {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AppEvent);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'AppEvent()';
}


}

/// @nodoc
class $AppEventCopyWith<$Res>  {
$AppEventCopyWith(AppEvent _, $Res Function(AppEvent) __);
}


/// Adds pattern-matching-related methods to [AppEvent].
extension AppEventPatterns on AppEvent {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( AppEvent_DataChanged value)?  dataChanged,TResult Function( AppEvent_SyncStatus value)?  syncStatus,TResult Function( AppEvent_ForwardStopped value)?  forwardStopped,TResult Function( AppEvent_Prompt value)?  prompt,TResult Function( AppEvent_TermChanged value)?  termChanged,TResult Function( AppEvent_TermSignal value)?  termSignal,TResult Function( AppEvent_TermClipboard value)?  termClipboard,TResult Function( AppEvent_UpdateChanged value)?  updateChanged,TResult Function( AppEvent_VoiceChanged value)?  voiceChanged,TResult Function( AppEvent_DevicesChanged value)?  devicesChanged,TResult Function( AppEvent_OpenPage value)?  openPage,required TResult orElse(),}){
final _that = this;
switch (_that) {
case AppEvent_DataChanged() when dataChanged != null:
return dataChanged(_that);case AppEvent_SyncStatus() when syncStatus != null:
return syncStatus(_that);case AppEvent_ForwardStopped() when forwardStopped != null:
return forwardStopped(_that);case AppEvent_Prompt() when prompt != null:
return prompt(_that);case AppEvent_TermChanged() when termChanged != null:
return termChanged(_that);case AppEvent_TermSignal() when termSignal != null:
return termSignal(_that);case AppEvent_TermClipboard() when termClipboard != null:
return termClipboard(_that);case AppEvent_UpdateChanged() when updateChanged != null:
return updateChanged(_that);case AppEvent_VoiceChanged() when voiceChanged != null:
return voiceChanged(_that);case AppEvent_DevicesChanged() when devicesChanged != null:
return devicesChanged(_that);case AppEvent_OpenPage() when openPage != null:
return openPage(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( AppEvent_DataChanged value)  dataChanged,required TResult Function( AppEvent_SyncStatus value)  syncStatus,required TResult Function( AppEvent_ForwardStopped value)  forwardStopped,required TResult Function( AppEvent_Prompt value)  prompt,required TResult Function( AppEvent_TermChanged value)  termChanged,required TResult Function( AppEvent_TermSignal value)  termSignal,required TResult Function( AppEvent_TermClipboard value)  termClipboard,required TResult Function( AppEvent_UpdateChanged value)  updateChanged,required TResult Function( AppEvent_VoiceChanged value)  voiceChanged,required TResult Function( AppEvent_DevicesChanged value)  devicesChanged,required TResult Function( AppEvent_OpenPage value)  openPage,}){
final _that = this;
switch (_that) {
case AppEvent_DataChanged():
return dataChanged(_that);case AppEvent_SyncStatus():
return syncStatus(_that);case AppEvent_ForwardStopped():
return forwardStopped(_that);case AppEvent_Prompt():
return prompt(_that);case AppEvent_TermChanged():
return termChanged(_that);case AppEvent_TermSignal():
return termSignal(_that);case AppEvent_TermClipboard():
return termClipboard(_that);case AppEvent_UpdateChanged():
return updateChanged(_that);case AppEvent_VoiceChanged():
return voiceChanged(_that);case AppEvent_DevicesChanged():
return devicesChanged(_that);case AppEvent_OpenPage():
return openPage(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( AppEvent_DataChanged value)?  dataChanged,TResult? Function( AppEvent_SyncStatus value)?  syncStatus,TResult? Function( AppEvent_ForwardStopped value)?  forwardStopped,TResult? Function( AppEvent_Prompt value)?  prompt,TResult? Function( AppEvent_TermChanged value)?  termChanged,TResult? Function( AppEvent_TermSignal value)?  termSignal,TResult? Function( AppEvent_TermClipboard value)?  termClipboard,TResult? Function( AppEvent_UpdateChanged value)?  updateChanged,TResult? Function( AppEvent_VoiceChanged value)?  voiceChanged,TResult? Function( AppEvent_DevicesChanged value)?  devicesChanged,TResult? Function( AppEvent_OpenPage value)?  openPage,}){
final _that = this;
switch (_that) {
case AppEvent_DataChanged() when dataChanged != null:
return dataChanged(_that);case AppEvent_SyncStatus() when syncStatus != null:
return syncStatus(_that);case AppEvent_ForwardStopped() when forwardStopped != null:
return forwardStopped(_that);case AppEvent_Prompt() when prompt != null:
return prompt(_that);case AppEvent_TermChanged() when termChanged != null:
return termChanged(_that);case AppEvent_TermSignal() when termSignal != null:
return termSignal(_that);case AppEvent_TermClipboard() when termClipboard != null:
return termClipboard(_that);case AppEvent_UpdateChanged() when updateChanged != null:
return updateChanged(_that);case AppEvent_VoiceChanged() when voiceChanged != null:
return voiceChanged(_that);case AppEvent_DevicesChanged() when devicesChanged != null:
return devicesChanged(_that);case AppEvent_OpenPage() when openPage != null:
return openPage(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function()?  dataChanged,TResult Function( SyncStatusDto field0)?  syncStatus,TResult Function( String ruleId,  String? reason)?  forwardStopped,TResult Function( int id,  String title,  PromptKindDto kind)?  prompt,TResult Function( int id)?  termChanged,TResult Function( int id,  TermSignal signal)?  termSignal,TResult Function( int id,  String text)?  termClipboard,TResult Function()?  updateChanged,TResult Function()?  voiceChanged,TResult Function()?  devicesChanged,TResult Function( String? url)?  openPage,required TResult orElse(),}) {final _that = this;
switch (_that) {
case AppEvent_DataChanged() when dataChanged != null:
return dataChanged();case AppEvent_SyncStatus() when syncStatus != null:
return syncStatus(_that.field0);case AppEvent_ForwardStopped() when forwardStopped != null:
return forwardStopped(_that.ruleId,_that.reason);case AppEvent_Prompt() when prompt != null:
return prompt(_that.id,_that.title,_that.kind);case AppEvent_TermChanged() when termChanged != null:
return termChanged(_that.id);case AppEvent_TermSignal() when termSignal != null:
return termSignal(_that.id,_that.signal);case AppEvent_TermClipboard() when termClipboard != null:
return termClipboard(_that.id,_that.text);case AppEvent_UpdateChanged() when updateChanged != null:
return updateChanged();case AppEvent_VoiceChanged() when voiceChanged != null:
return voiceChanged();case AppEvent_DevicesChanged() when devicesChanged != null:
return devicesChanged();case AppEvent_OpenPage() when openPage != null:
return openPage(_that.url);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function()  dataChanged,required TResult Function( SyncStatusDto field0)  syncStatus,required TResult Function( String ruleId,  String? reason)  forwardStopped,required TResult Function( int id,  String title,  PromptKindDto kind)  prompt,required TResult Function( int id)  termChanged,required TResult Function( int id,  TermSignal signal)  termSignal,required TResult Function( int id,  String text)  termClipboard,required TResult Function()  updateChanged,required TResult Function()  voiceChanged,required TResult Function()  devicesChanged,required TResult Function( String? url)  openPage,}) {final _that = this;
switch (_that) {
case AppEvent_DataChanged():
return dataChanged();case AppEvent_SyncStatus():
return syncStatus(_that.field0);case AppEvent_ForwardStopped():
return forwardStopped(_that.ruleId,_that.reason);case AppEvent_Prompt():
return prompt(_that.id,_that.title,_that.kind);case AppEvent_TermChanged():
return termChanged(_that.id);case AppEvent_TermSignal():
return termSignal(_that.id,_that.signal);case AppEvent_TermClipboard():
return termClipboard(_that.id,_that.text);case AppEvent_UpdateChanged():
return updateChanged();case AppEvent_VoiceChanged():
return voiceChanged();case AppEvent_DevicesChanged():
return devicesChanged();case AppEvent_OpenPage():
return openPage(_that.url);}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function()?  dataChanged,TResult? Function( SyncStatusDto field0)?  syncStatus,TResult? Function( String ruleId,  String? reason)?  forwardStopped,TResult? Function( int id,  String title,  PromptKindDto kind)?  prompt,TResult? Function( int id)?  termChanged,TResult? Function( int id,  TermSignal signal)?  termSignal,TResult? Function( int id,  String text)?  termClipboard,TResult? Function()?  updateChanged,TResult? Function()?  voiceChanged,TResult? Function()?  devicesChanged,TResult? Function( String? url)?  openPage,}) {final _that = this;
switch (_that) {
case AppEvent_DataChanged() when dataChanged != null:
return dataChanged();case AppEvent_SyncStatus() when syncStatus != null:
return syncStatus(_that.field0);case AppEvent_ForwardStopped() when forwardStopped != null:
return forwardStopped(_that.ruleId,_that.reason);case AppEvent_Prompt() when prompt != null:
return prompt(_that.id,_that.title,_that.kind);case AppEvent_TermChanged() when termChanged != null:
return termChanged(_that.id);case AppEvent_TermSignal() when termSignal != null:
return termSignal(_that.id,_that.signal);case AppEvent_TermClipboard() when termClipboard != null:
return termClipboard(_that.id,_that.text);case AppEvent_UpdateChanged() when updateChanged != null:
return updateChanged();case AppEvent_VoiceChanged() when voiceChanged != null:
return voiceChanged();case AppEvent_DevicesChanged() when devicesChanged != null:
return devicesChanged();case AppEvent_OpenPage() when openPage != null:
return openPage(_that.url);case _:
  return null;

}
}

}

/// @nodoc


class AppEvent_DataChanged extends AppEvent {
  const AppEvent_DataChanged(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AppEvent_DataChanged);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'AppEvent.dataChanged()';
}


}




/// @nodoc


class AppEvent_SyncStatus extends AppEvent {
  const AppEvent_SyncStatus(this.field0): super._();
  

 final  SyncStatusDto field0;

/// Create a copy of AppEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$AppEvent_SyncStatusCopyWith<AppEvent_SyncStatus> get copyWith => _$AppEvent_SyncStatusCopyWithImpl<AppEvent_SyncStatus>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AppEvent_SyncStatus&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode => Object.hash(runtimeType,field0);

@override
String toString() {
  return 'AppEvent.syncStatus(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $AppEvent_SyncStatusCopyWith<$Res> implements $AppEventCopyWith<$Res> {
  factory $AppEvent_SyncStatusCopyWith(AppEvent_SyncStatus value, $Res Function(AppEvent_SyncStatus) _then) = _$AppEvent_SyncStatusCopyWithImpl;
@useResult
$Res call({
 SyncStatusDto field0
});




}
/// @nodoc
class _$AppEvent_SyncStatusCopyWithImpl<$Res>
    implements $AppEvent_SyncStatusCopyWith<$Res> {
  _$AppEvent_SyncStatusCopyWithImpl(this._self, this._then);

  final AppEvent_SyncStatus _self;
  final $Res Function(AppEvent_SyncStatus) _then;

/// Create a copy of AppEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(AppEvent_SyncStatus(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as SyncStatusDto,
  ));
}


}

/// @nodoc


class AppEvent_ForwardStopped extends AppEvent {
  const AppEvent_ForwardStopped({required this.ruleId, this.reason}): super._();
  

 final  String ruleId;
 final  String? reason;

/// Create a copy of AppEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$AppEvent_ForwardStoppedCopyWith<AppEvent_ForwardStopped> get copyWith => _$AppEvent_ForwardStoppedCopyWithImpl<AppEvent_ForwardStopped>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AppEvent_ForwardStopped&&(identical(other.ruleId, ruleId) || other.ruleId == ruleId)&&(identical(other.reason, reason) || other.reason == reason));
}


@override
int get hashCode => Object.hash(runtimeType,ruleId,reason);

@override
String toString() {
  return 'AppEvent.forwardStopped(ruleId: $ruleId, reason: $reason)';
}


}

/// @nodoc
abstract mixin class $AppEvent_ForwardStoppedCopyWith<$Res> implements $AppEventCopyWith<$Res> {
  factory $AppEvent_ForwardStoppedCopyWith(AppEvent_ForwardStopped value, $Res Function(AppEvent_ForwardStopped) _then) = _$AppEvent_ForwardStoppedCopyWithImpl;
@useResult
$Res call({
 String ruleId, String? reason
});




}
/// @nodoc
class _$AppEvent_ForwardStoppedCopyWithImpl<$Res>
    implements $AppEvent_ForwardStoppedCopyWith<$Res> {
  _$AppEvent_ForwardStoppedCopyWithImpl(this._self, this._then);

  final AppEvent_ForwardStopped _self;
  final $Res Function(AppEvent_ForwardStopped) _then;

/// Create a copy of AppEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? ruleId = null,Object? reason = freezed,}) {
  return _then(AppEvent_ForwardStopped(
ruleId: null == ruleId ? _self.ruleId : ruleId // ignore: cast_nullable_to_non_nullable
as String,reason: freezed == reason ? _self.reason : reason // ignore: cast_nullable_to_non_nullable
as String?,
  ));
}


}

/// @nodoc


class AppEvent_Prompt extends AppEvent {
  const AppEvent_Prompt({required this.id, required this.title, required this.kind}): super._();
  

 final  int id;
 final  String title;
 final  PromptKindDto kind;

/// Create a copy of AppEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$AppEvent_PromptCopyWith<AppEvent_Prompt> get copyWith => _$AppEvent_PromptCopyWithImpl<AppEvent_Prompt>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AppEvent_Prompt&&(identical(other.id, id) || other.id == id)&&(identical(other.title, title) || other.title == title)&&(identical(other.kind, kind) || other.kind == kind));
}


@override
int get hashCode => Object.hash(runtimeType,id,title,kind);

@override
String toString() {
  return 'AppEvent.prompt(id: $id, title: $title, kind: $kind)';
}


}

/// @nodoc
abstract mixin class $AppEvent_PromptCopyWith<$Res> implements $AppEventCopyWith<$Res> {
  factory $AppEvent_PromptCopyWith(AppEvent_Prompt value, $Res Function(AppEvent_Prompt) _then) = _$AppEvent_PromptCopyWithImpl;
@useResult
$Res call({
 int id, String title, PromptKindDto kind
});


$PromptKindDtoCopyWith<$Res> get kind;

}
/// @nodoc
class _$AppEvent_PromptCopyWithImpl<$Res>
    implements $AppEvent_PromptCopyWith<$Res> {
  _$AppEvent_PromptCopyWithImpl(this._self, this._then);

  final AppEvent_Prompt _self;
  final $Res Function(AppEvent_Prompt) _then;

/// Create a copy of AppEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? id = null,Object? title = null,Object? kind = null,}) {
  return _then(AppEvent_Prompt(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as int,title: null == title ? _self.title : title // ignore: cast_nullable_to_non_nullable
as String,kind: null == kind ? _self.kind : kind // ignore: cast_nullable_to_non_nullable
as PromptKindDto,
  ));
}

/// Create a copy of AppEvent
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$PromptKindDtoCopyWith<$Res> get kind {
  
  return $PromptKindDtoCopyWith<$Res>(_self.kind, (value) {
    return _then(_self.copyWith(kind: value));
  });
}
}

/// @nodoc


class AppEvent_TermChanged extends AppEvent {
  const AppEvent_TermChanged({required this.id}): super._();
  

 final  int id;

/// Create a copy of AppEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$AppEvent_TermChangedCopyWith<AppEvent_TermChanged> get copyWith => _$AppEvent_TermChangedCopyWithImpl<AppEvent_TermChanged>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AppEvent_TermChanged&&(identical(other.id, id) || other.id == id));
}


@override
int get hashCode => Object.hash(runtimeType,id);

@override
String toString() {
  return 'AppEvent.termChanged(id: $id)';
}


}

/// @nodoc
abstract mixin class $AppEvent_TermChangedCopyWith<$Res> implements $AppEventCopyWith<$Res> {
  factory $AppEvent_TermChangedCopyWith(AppEvent_TermChanged value, $Res Function(AppEvent_TermChanged) _then) = _$AppEvent_TermChangedCopyWithImpl;
@useResult
$Res call({
 int id
});




}
/// @nodoc
class _$AppEvent_TermChangedCopyWithImpl<$Res>
    implements $AppEvent_TermChangedCopyWith<$Res> {
  _$AppEvent_TermChangedCopyWithImpl(this._self, this._then);

  final AppEvent_TermChanged _self;
  final $Res Function(AppEvent_TermChanged) _then;

/// Create a copy of AppEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? id = null,}) {
  return _then(AppEvent_TermChanged(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as int,
  ));
}


}

/// @nodoc


class AppEvent_TermSignal extends AppEvent {
  const AppEvent_TermSignal({required this.id, required this.signal}): super._();
  

 final  int id;
 final  TermSignal signal;

/// Create a copy of AppEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$AppEvent_TermSignalCopyWith<AppEvent_TermSignal> get copyWith => _$AppEvent_TermSignalCopyWithImpl<AppEvent_TermSignal>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AppEvent_TermSignal&&(identical(other.id, id) || other.id == id)&&(identical(other.signal, signal) || other.signal == signal));
}


@override
int get hashCode => Object.hash(runtimeType,id,signal);

@override
String toString() {
  return 'AppEvent.termSignal(id: $id, signal: $signal)';
}


}

/// @nodoc
abstract mixin class $AppEvent_TermSignalCopyWith<$Res> implements $AppEventCopyWith<$Res> {
  factory $AppEvent_TermSignalCopyWith(AppEvent_TermSignal value, $Res Function(AppEvent_TermSignal) _then) = _$AppEvent_TermSignalCopyWithImpl;
@useResult
$Res call({
 int id, TermSignal signal
});




}
/// @nodoc
class _$AppEvent_TermSignalCopyWithImpl<$Res>
    implements $AppEvent_TermSignalCopyWith<$Res> {
  _$AppEvent_TermSignalCopyWithImpl(this._self, this._then);

  final AppEvent_TermSignal _self;
  final $Res Function(AppEvent_TermSignal) _then;

/// Create a copy of AppEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? id = null,Object? signal = null,}) {
  return _then(AppEvent_TermSignal(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as int,signal: null == signal ? _self.signal : signal // ignore: cast_nullable_to_non_nullable
as TermSignal,
  ));
}


}

/// @nodoc


class AppEvent_TermClipboard extends AppEvent {
  const AppEvent_TermClipboard({required this.id, required this.text}): super._();
  

 final  int id;
 final  String text;

/// Create a copy of AppEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$AppEvent_TermClipboardCopyWith<AppEvent_TermClipboard> get copyWith => _$AppEvent_TermClipboardCopyWithImpl<AppEvent_TermClipboard>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AppEvent_TermClipboard&&(identical(other.id, id) || other.id == id)&&(identical(other.text, text) || other.text == text));
}


@override
int get hashCode => Object.hash(runtimeType,id,text);

@override
String toString() {
  return 'AppEvent.termClipboard(id: $id, text: $text)';
}


}

/// @nodoc
abstract mixin class $AppEvent_TermClipboardCopyWith<$Res> implements $AppEventCopyWith<$Res> {
  factory $AppEvent_TermClipboardCopyWith(AppEvent_TermClipboard value, $Res Function(AppEvent_TermClipboard) _then) = _$AppEvent_TermClipboardCopyWithImpl;
@useResult
$Res call({
 int id, String text
});




}
/// @nodoc
class _$AppEvent_TermClipboardCopyWithImpl<$Res>
    implements $AppEvent_TermClipboardCopyWith<$Res> {
  _$AppEvent_TermClipboardCopyWithImpl(this._self, this._then);

  final AppEvent_TermClipboard _self;
  final $Res Function(AppEvent_TermClipboard) _then;

/// Create a copy of AppEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? id = null,Object? text = null,}) {
  return _then(AppEvent_TermClipboard(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as int,text: null == text ? _self.text : text // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class AppEvent_UpdateChanged extends AppEvent {
  const AppEvent_UpdateChanged(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AppEvent_UpdateChanged);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'AppEvent.updateChanged()';
}


}




/// @nodoc


class AppEvent_VoiceChanged extends AppEvent {
  const AppEvent_VoiceChanged(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AppEvent_VoiceChanged);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'AppEvent.voiceChanged()';
}


}




/// @nodoc


class AppEvent_DevicesChanged extends AppEvent {
  const AppEvent_DevicesChanged(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AppEvent_DevicesChanged);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'AppEvent.devicesChanged()';
}


}




/// @nodoc


class AppEvent_OpenPage extends AppEvent {
  const AppEvent_OpenPage({this.url}): super._();
  

 final  String? url;

/// Create a copy of AppEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$AppEvent_OpenPageCopyWith<AppEvent_OpenPage> get copyWith => _$AppEvent_OpenPageCopyWithImpl<AppEvent_OpenPage>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is AppEvent_OpenPage&&(identical(other.url, url) || other.url == url));
}


@override
int get hashCode => Object.hash(runtimeType,url);

@override
String toString() {
  return 'AppEvent.openPage(url: $url)';
}


}

/// @nodoc
abstract mixin class $AppEvent_OpenPageCopyWith<$Res> implements $AppEventCopyWith<$Res> {
  factory $AppEvent_OpenPageCopyWith(AppEvent_OpenPage value, $Res Function(AppEvent_OpenPage) _then) = _$AppEvent_OpenPageCopyWithImpl;
@useResult
$Res call({
 String? url
});




}
/// @nodoc
class _$AppEvent_OpenPageCopyWithImpl<$Res>
    implements $AppEvent_OpenPageCopyWith<$Res> {
  _$AppEvent_OpenPageCopyWithImpl(this._self, this._then);

  final AppEvent_OpenPage _self;
  final $Res Function(AppEvent_OpenPage) _then;

/// Create a copy of AppEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? url = freezed,}) {
  return _then(AppEvent_OpenPage(
url: freezed == url ? _self.url : url // ignore: cast_nullable_to_non_nullable
as String?,
  ));
}


}

/// @nodoc
mixin _$PromptKindDto {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PromptKindDto);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'PromptKindDto()';
}


}

/// @nodoc
class $PromptKindDtoCopyWith<$Res>  {
$PromptKindDtoCopyWith(PromptKindDto _, $Res Function(PromptKindDto) __);
}


/// Adds pattern-matching-related methods to [PromptKindDto].
extension PromptKindDtoPatterns on PromptKindDto {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( PromptKindDto_Password value)?  password,TResult Function( PromptKindDto_Passphrase value)?  passphrase,TResult Function( PromptKindDto_KeyboardInteractive value)?  keyboardInteractive,TResult Function( PromptKindDto_HostKey value)?  hostKey,TResult Function( PromptKindDto_Device value)?  device,TResult Function( PromptKindDto_Keep value)?  keep,required TResult orElse(),}){
final _that = this;
switch (_that) {
case PromptKindDto_Password() when password != null:
return password(_that);case PromptKindDto_Passphrase() when passphrase != null:
return passphrase(_that);case PromptKindDto_KeyboardInteractive() when keyboardInteractive != null:
return keyboardInteractive(_that);case PromptKindDto_HostKey() when hostKey != null:
return hostKey(_that);case PromptKindDto_Device() when device != null:
return device(_that);case PromptKindDto_Keep() when keep != null:
return keep(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( PromptKindDto_Password value)  password,required TResult Function( PromptKindDto_Passphrase value)  passphrase,required TResult Function( PromptKindDto_KeyboardInteractive value)  keyboardInteractive,required TResult Function( PromptKindDto_HostKey value)  hostKey,required TResult Function( PromptKindDto_Device value)  device,required TResult Function( PromptKindDto_Keep value)  keep,}){
final _that = this;
switch (_that) {
case PromptKindDto_Password():
return password(_that);case PromptKindDto_Passphrase():
return passphrase(_that);case PromptKindDto_KeyboardInteractive():
return keyboardInteractive(_that);case PromptKindDto_HostKey():
return hostKey(_that);case PromptKindDto_Device():
return device(_that);case PromptKindDto_Keep():
return keep(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( PromptKindDto_Password value)?  password,TResult? Function( PromptKindDto_Passphrase value)?  passphrase,TResult? Function( PromptKindDto_KeyboardInteractive value)?  keyboardInteractive,TResult? Function( PromptKindDto_HostKey value)?  hostKey,TResult? Function( PromptKindDto_Device value)?  device,TResult? Function( PromptKindDto_Keep value)?  keep,}){
final _that = this;
switch (_that) {
case PromptKindDto_Password() when password != null:
return password(_that);case PromptKindDto_Passphrase() when passphrase != null:
return passphrase(_that);case PromptKindDto_KeyboardInteractive() when keyboardInteractive != null:
return keyboardInteractive(_that);case PromptKindDto_HostKey() when hostKey != null:
return hostKey(_that);case PromptKindDto_Device() when device != null:
return device(_that);case PromptKindDto_Keep() when keep != null:
return keep(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( String username,  String host)?  password,TResult Function( String keyLabel)?  passphrase,TResult Function( String name,  String instructions,  List<KeyboardPromptDto> prompts)?  keyboardInteractive,TResult Function( String host,  int port,  String keyType,  String fingerprint,  String? previousFingerprint)?  hostKey,TResult Function( String name,  String os,  bool tabs)?  device,TResult Function( String host)?  keep,required TResult orElse(),}) {final _that = this;
switch (_that) {
case PromptKindDto_Password() when password != null:
return password(_that.username,_that.host);case PromptKindDto_Passphrase() when passphrase != null:
return passphrase(_that.keyLabel);case PromptKindDto_KeyboardInteractive() when keyboardInteractive != null:
return keyboardInteractive(_that.name,_that.instructions,_that.prompts);case PromptKindDto_HostKey() when hostKey != null:
return hostKey(_that.host,_that.port,_that.keyType,_that.fingerprint,_that.previousFingerprint);case PromptKindDto_Device() when device != null:
return device(_that.name,_that.os,_that.tabs);case PromptKindDto_Keep() when keep != null:
return keep(_that.host);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( String username,  String host)  password,required TResult Function( String keyLabel)  passphrase,required TResult Function( String name,  String instructions,  List<KeyboardPromptDto> prompts)  keyboardInteractive,required TResult Function( String host,  int port,  String keyType,  String fingerprint,  String? previousFingerprint)  hostKey,required TResult Function( String name,  String os,  bool tabs)  device,required TResult Function( String host)  keep,}) {final _that = this;
switch (_that) {
case PromptKindDto_Password():
return password(_that.username,_that.host);case PromptKindDto_Passphrase():
return passphrase(_that.keyLabel);case PromptKindDto_KeyboardInteractive():
return keyboardInteractive(_that.name,_that.instructions,_that.prompts);case PromptKindDto_HostKey():
return hostKey(_that.host,_that.port,_that.keyType,_that.fingerprint,_that.previousFingerprint);case PromptKindDto_Device():
return device(_that.name,_that.os,_that.tabs);case PromptKindDto_Keep():
return keep(_that.host);}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( String username,  String host)?  password,TResult? Function( String keyLabel)?  passphrase,TResult? Function( String name,  String instructions,  List<KeyboardPromptDto> prompts)?  keyboardInteractive,TResult? Function( String host,  int port,  String keyType,  String fingerprint,  String? previousFingerprint)?  hostKey,TResult? Function( String name,  String os,  bool tabs)?  device,TResult? Function( String host)?  keep,}) {final _that = this;
switch (_that) {
case PromptKindDto_Password() when password != null:
return password(_that.username,_that.host);case PromptKindDto_Passphrase() when passphrase != null:
return passphrase(_that.keyLabel);case PromptKindDto_KeyboardInteractive() when keyboardInteractive != null:
return keyboardInteractive(_that.name,_that.instructions,_that.prompts);case PromptKindDto_HostKey() when hostKey != null:
return hostKey(_that.host,_that.port,_that.keyType,_that.fingerprint,_that.previousFingerprint);case PromptKindDto_Device() when device != null:
return device(_that.name,_that.os,_that.tabs);case PromptKindDto_Keep() when keep != null:
return keep(_that.host);case _:
  return null;

}
}

}

/// @nodoc


class PromptKindDto_Password extends PromptKindDto {
  const PromptKindDto_Password({required this.username, required this.host}): super._();
  

 final  String username;
 final  String host;

/// Create a copy of PromptKindDto
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$PromptKindDto_PasswordCopyWith<PromptKindDto_Password> get copyWith => _$PromptKindDto_PasswordCopyWithImpl<PromptKindDto_Password>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PromptKindDto_Password&&(identical(other.username, username) || other.username == username)&&(identical(other.host, host) || other.host == host));
}


@override
int get hashCode => Object.hash(runtimeType,username,host);

@override
String toString() {
  return 'PromptKindDto.password(username: $username, host: $host)';
}


}

/// @nodoc
abstract mixin class $PromptKindDto_PasswordCopyWith<$Res> implements $PromptKindDtoCopyWith<$Res> {
  factory $PromptKindDto_PasswordCopyWith(PromptKindDto_Password value, $Res Function(PromptKindDto_Password) _then) = _$PromptKindDto_PasswordCopyWithImpl;
@useResult
$Res call({
 String username, String host
});




}
/// @nodoc
class _$PromptKindDto_PasswordCopyWithImpl<$Res>
    implements $PromptKindDto_PasswordCopyWith<$Res> {
  _$PromptKindDto_PasswordCopyWithImpl(this._self, this._then);

  final PromptKindDto_Password _self;
  final $Res Function(PromptKindDto_Password) _then;

/// Create a copy of PromptKindDto
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? username = null,Object? host = null,}) {
  return _then(PromptKindDto_Password(
username: null == username ? _self.username : username // ignore: cast_nullable_to_non_nullable
as String,host: null == host ? _self.host : host // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class PromptKindDto_Passphrase extends PromptKindDto {
  const PromptKindDto_Passphrase({required this.keyLabel}): super._();
  

 final  String keyLabel;

/// Create a copy of PromptKindDto
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$PromptKindDto_PassphraseCopyWith<PromptKindDto_Passphrase> get copyWith => _$PromptKindDto_PassphraseCopyWithImpl<PromptKindDto_Passphrase>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PromptKindDto_Passphrase&&(identical(other.keyLabel, keyLabel) || other.keyLabel == keyLabel));
}


@override
int get hashCode => Object.hash(runtimeType,keyLabel);

@override
String toString() {
  return 'PromptKindDto.passphrase(keyLabel: $keyLabel)';
}


}

/// @nodoc
abstract mixin class $PromptKindDto_PassphraseCopyWith<$Res> implements $PromptKindDtoCopyWith<$Res> {
  factory $PromptKindDto_PassphraseCopyWith(PromptKindDto_Passphrase value, $Res Function(PromptKindDto_Passphrase) _then) = _$PromptKindDto_PassphraseCopyWithImpl;
@useResult
$Res call({
 String keyLabel
});




}
/// @nodoc
class _$PromptKindDto_PassphraseCopyWithImpl<$Res>
    implements $PromptKindDto_PassphraseCopyWith<$Res> {
  _$PromptKindDto_PassphraseCopyWithImpl(this._self, this._then);

  final PromptKindDto_Passphrase _self;
  final $Res Function(PromptKindDto_Passphrase) _then;

/// Create a copy of PromptKindDto
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? keyLabel = null,}) {
  return _then(PromptKindDto_Passphrase(
keyLabel: null == keyLabel ? _self.keyLabel : keyLabel // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class PromptKindDto_KeyboardInteractive extends PromptKindDto {
  const PromptKindDto_KeyboardInteractive({required this.name, required this.instructions, required  List<KeyboardPromptDto> prompts}): _prompts = prompts,super._();
  

 final  String name;
 final  String instructions;
 final  List<KeyboardPromptDto> _prompts;
 List<KeyboardPromptDto> get prompts {
  if (_prompts is EqualUnmodifiableListView) return _prompts;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_prompts);
}


/// Create a copy of PromptKindDto
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$PromptKindDto_KeyboardInteractiveCopyWith<PromptKindDto_KeyboardInteractive> get copyWith => _$PromptKindDto_KeyboardInteractiveCopyWithImpl<PromptKindDto_KeyboardInteractive>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PromptKindDto_KeyboardInteractive&&(identical(other.name, name) || other.name == name)&&(identical(other.instructions, instructions) || other.instructions == instructions)&&const DeepCollectionEquality().equals(other._prompts, _prompts));
}


@override
int get hashCode => Object.hash(runtimeType,name,instructions,const DeepCollectionEquality().hash(_prompts));

@override
String toString() {
  return 'PromptKindDto.keyboardInteractive(name: $name, instructions: $instructions, prompts: $prompts)';
}


}

/// @nodoc
abstract mixin class $PromptKindDto_KeyboardInteractiveCopyWith<$Res> implements $PromptKindDtoCopyWith<$Res> {
  factory $PromptKindDto_KeyboardInteractiveCopyWith(PromptKindDto_KeyboardInteractive value, $Res Function(PromptKindDto_KeyboardInteractive) _then) = _$PromptKindDto_KeyboardInteractiveCopyWithImpl;
@useResult
$Res call({
 String name, String instructions, List<KeyboardPromptDto> prompts
});




}
/// @nodoc
class _$PromptKindDto_KeyboardInteractiveCopyWithImpl<$Res>
    implements $PromptKindDto_KeyboardInteractiveCopyWith<$Res> {
  _$PromptKindDto_KeyboardInteractiveCopyWithImpl(this._self, this._then);

  final PromptKindDto_KeyboardInteractive _self;
  final $Res Function(PromptKindDto_KeyboardInteractive) _then;

/// Create a copy of PromptKindDto
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? name = null,Object? instructions = null,Object? prompts = null,}) {
  return _then(PromptKindDto_KeyboardInteractive(
name: null == name ? _self.name : name // ignore: cast_nullable_to_non_nullable
as String,instructions: null == instructions ? _self.instructions : instructions // ignore: cast_nullable_to_non_nullable
as String,prompts: null == prompts ? _self._prompts : prompts // ignore: cast_nullable_to_non_nullable
as List<KeyboardPromptDto>,
  ));
}


}

/// @nodoc


class PromptKindDto_HostKey extends PromptKindDto {
  const PromptKindDto_HostKey({required this.host, required this.port, required this.keyType, required this.fingerprint, this.previousFingerprint}): super._();
  

 final  String host;
 final  int port;
 final  String keyType;
 final  String fingerprint;
 final  String? previousFingerprint;

/// Create a copy of PromptKindDto
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$PromptKindDto_HostKeyCopyWith<PromptKindDto_HostKey> get copyWith => _$PromptKindDto_HostKeyCopyWithImpl<PromptKindDto_HostKey>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PromptKindDto_HostKey&&(identical(other.host, host) || other.host == host)&&(identical(other.port, port) || other.port == port)&&(identical(other.keyType, keyType) || other.keyType == keyType)&&(identical(other.fingerprint, fingerprint) || other.fingerprint == fingerprint)&&(identical(other.previousFingerprint, previousFingerprint) || other.previousFingerprint == previousFingerprint));
}


@override
int get hashCode => Object.hash(runtimeType,host,port,keyType,fingerprint,previousFingerprint);

@override
String toString() {
  return 'PromptKindDto.hostKey(host: $host, port: $port, keyType: $keyType, fingerprint: $fingerprint, previousFingerprint: $previousFingerprint)';
}


}

/// @nodoc
abstract mixin class $PromptKindDto_HostKeyCopyWith<$Res> implements $PromptKindDtoCopyWith<$Res> {
  factory $PromptKindDto_HostKeyCopyWith(PromptKindDto_HostKey value, $Res Function(PromptKindDto_HostKey) _then) = _$PromptKindDto_HostKeyCopyWithImpl;
@useResult
$Res call({
 String host, int port, String keyType, String fingerprint, String? previousFingerprint
});




}
/// @nodoc
class _$PromptKindDto_HostKeyCopyWithImpl<$Res>
    implements $PromptKindDto_HostKeyCopyWith<$Res> {
  _$PromptKindDto_HostKeyCopyWithImpl(this._self, this._then);

  final PromptKindDto_HostKey _self;
  final $Res Function(PromptKindDto_HostKey) _then;

/// Create a copy of PromptKindDto
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? host = null,Object? port = null,Object? keyType = null,Object? fingerprint = null,Object? previousFingerprint = freezed,}) {
  return _then(PromptKindDto_HostKey(
host: null == host ? _self.host : host // ignore: cast_nullable_to_non_nullable
as String,port: null == port ? _self.port : port // ignore: cast_nullable_to_non_nullable
as int,keyType: null == keyType ? _self.keyType : keyType // ignore: cast_nullable_to_non_nullable
as String,fingerprint: null == fingerprint ? _self.fingerprint : fingerprint // ignore: cast_nullable_to_non_nullable
as String,previousFingerprint: freezed == previousFingerprint ? _self.previousFingerprint : previousFingerprint // ignore: cast_nullable_to_non_nullable
as String?,
  ));
}


}

/// @nodoc


class PromptKindDto_Device extends PromptKindDto {
  const PromptKindDto_Device({required this.name, required this.os, required this.tabs}): super._();
  

 final  String name;
 final  String os;
 final  bool tabs;

/// Create a copy of PromptKindDto
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$PromptKindDto_DeviceCopyWith<PromptKindDto_Device> get copyWith => _$PromptKindDto_DeviceCopyWithImpl<PromptKindDto_Device>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PromptKindDto_Device&&(identical(other.name, name) || other.name == name)&&(identical(other.os, os) || other.os == os)&&(identical(other.tabs, tabs) || other.tabs == tabs));
}


@override
int get hashCode => Object.hash(runtimeType,name,os,tabs);

@override
String toString() {
  return 'PromptKindDto.device(name: $name, os: $os, tabs: $tabs)';
}


}

/// @nodoc
abstract mixin class $PromptKindDto_DeviceCopyWith<$Res> implements $PromptKindDtoCopyWith<$Res> {
  factory $PromptKindDto_DeviceCopyWith(PromptKindDto_Device value, $Res Function(PromptKindDto_Device) _then) = _$PromptKindDto_DeviceCopyWithImpl;
@useResult
$Res call({
 String name, String os, bool tabs
});




}
/// @nodoc
class _$PromptKindDto_DeviceCopyWithImpl<$Res>
    implements $PromptKindDto_DeviceCopyWith<$Res> {
  _$PromptKindDto_DeviceCopyWithImpl(this._self, this._then);

  final PromptKindDto_Device _self;
  final $Res Function(PromptKindDto_Device) _then;

/// Create a copy of PromptKindDto
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? name = null,Object? os = null,Object? tabs = null,}) {
  return _then(PromptKindDto_Device(
name: null == name ? _self.name : name // ignore: cast_nullable_to_non_nullable
as String,os: null == os ? _self.os : os // ignore: cast_nullable_to_non_nullable
as String,tabs: null == tabs ? _self.tabs : tabs // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}


}

/// @nodoc


class PromptKindDto_Keep extends PromptKindDto {
  const PromptKindDto_Keep({required this.host}): super._();
  

 final  String host;

/// Create a copy of PromptKindDto
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$PromptKindDto_KeepCopyWith<PromptKindDto_Keep> get copyWith => _$PromptKindDto_KeepCopyWithImpl<PromptKindDto_Keep>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PromptKindDto_Keep&&(identical(other.host, host) || other.host == host));
}


@override
int get hashCode => Object.hash(runtimeType,host);

@override
String toString() {
  return 'PromptKindDto.keep(host: $host)';
}


}

/// @nodoc
abstract mixin class $PromptKindDto_KeepCopyWith<$Res> implements $PromptKindDtoCopyWith<$Res> {
  factory $PromptKindDto_KeepCopyWith(PromptKindDto_Keep value, $Res Function(PromptKindDto_Keep) _then) = _$PromptKindDto_KeepCopyWithImpl;
@useResult
$Res call({
 String host
});




}
/// @nodoc
class _$PromptKindDto_KeepCopyWithImpl<$Res>
    implements $PromptKindDto_KeepCopyWith<$Res> {
  _$PromptKindDto_KeepCopyWithImpl(this._self, this._then);

  final PromptKindDto_Keep _self;
  final $Res Function(PromptKindDto_Keep) _then;

/// Create a copy of PromptKindDto
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? host = null,}) {
  return _then(PromptKindDto_Keep(
host: null == host ? _self.host : host // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc
mixin _$PromptReply {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PromptReply);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'PromptReply()';
}


}

/// @nodoc
class $PromptReplyCopyWith<$Res>  {
$PromptReplyCopyWith(PromptReply _, $Res Function(PromptReply) __);
}


/// Adds pattern-matching-related methods to [PromptReply].
extension PromptReplyPatterns on PromptReply {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( PromptReply_Answers value)?  answers,TResult Function( PromptReply_Accept value)?  accept,TResult Function( PromptReply_Cancel value)?  cancel,required TResult orElse(),}){
final _that = this;
switch (_that) {
case PromptReply_Answers() when answers != null:
return answers(_that);case PromptReply_Accept() when accept != null:
return accept(_that);case PromptReply_Cancel() when cancel != null:
return cancel(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( PromptReply_Answers value)  answers,required TResult Function( PromptReply_Accept value)  accept,required TResult Function( PromptReply_Cancel value)  cancel,}){
final _that = this;
switch (_that) {
case PromptReply_Answers():
return answers(_that);case PromptReply_Accept():
return accept(_that);case PromptReply_Cancel():
return cancel(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( PromptReply_Answers value)?  answers,TResult? Function( PromptReply_Accept value)?  accept,TResult? Function( PromptReply_Cancel value)?  cancel,}){
final _that = this;
switch (_that) {
case PromptReply_Answers() when answers != null:
return answers(_that);case PromptReply_Accept() when accept != null:
return accept(_that);case PromptReply_Cancel() when cancel != null:
return cancel(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( List<String> answers)?  answers,TResult Function()?  accept,TResult Function()?  cancel,required TResult orElse(),}) {final _that = this;
switch (_that) {
case PromptReply_Answers() when answers != null:
return answers(_that.answers);case PromptReply_Accept() when accept != null:
return accept();case PromptReply_Cancel() when cancel != null:
return cancel();case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( List<String> answers)  answers,required TResult Function()  accept,required TResult Function()  cancel,}) {final _that = this;
switch (_that) {
case PromptReply_Answers():
return answers(_that.answers);case PromptReply_Accept():
return accept();case PromptReply_Cancel():
return cancel();}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( List<String> answers)?  answers,TResult? Function()?  accept,TResult? Function()?  cancel,}) {final _that = this;
switch (_that) {
case PromptReply_Answers() when answers != null:
return answers(_that.answers);case PromptReply_Accept() when accept != null:
return accept();case PromptReply_Cancel() when cancel != null:
return cancel();case _:
  return null;

}
}

}

/// @nodoc


class PromptReply_Answers extends PromptReply {
  const PromptReply_Answers({required  List<String> answers}): _answers = answers,super._();
  

 final  List<String> _answers;
 List<String> get answers {
  if (_answers is EqualUnmodifiableListView) return _answers;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_answers);
}


/// Create a copy of PromptReply
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$PromptReply_AnswersCopyWith<PromptReply_Answers> get copyWith => _$PromptReply_AnswersCopyWithImpl<PromptReply_Answers>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PromptReply_Answers&&const DeepCollectionEquality().equals(other._answers, _answers));
}


@override
int get hashCode => Object.hash(runtimeType,const DeepCollectionEquality().hash(_answers));

@override
String toString() {
  return 'PromptReply.answers(answers: $answers)';
}


}

/// @nodoc
abstract mixin class $PromptReply_AnswersCopyWith<$Res> implements $PromptReplyCopyWith<$Res> {
  factory $PromptReply_AnswersCopyWith(PromptReply_Answers value, $Res Function(PromptReply_Answers) _then) = _$PromptReply_AnswersCopyWithImpl;
@useResult
$Res call({
 List<String> answers
});




}
/// @nodoc
class _$PromptReply_AnswersCopyWithImpl<$Res>
    implements $PromptReply_AnswersCopyWith<$Res> {
  _$PromptReply_AnswersCopyWithImpl(this._self, this._then);

  final PromptReply_Answers _self;
  final $Res Function(PromptReply_Answers) _then;

/// Create a copy of PromptReply
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? answers = null,}) {
  return _then(PromptReply_Answers(
answers: null == answers ? _self._answers : answers // ignore: cast_nullable_to_non_nullable
as List<String>,
  ));
}


}

/// @nodoc


class PromptReply_Accept extends PromptReply {
  const PromptReply_Accept(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PromptReply_Accept);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'PromptReply.accept()';
}


}




/// @nodoc


class PromptReply_Cancel extends PromptReply {
  const PromptReply_Cancel(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PromptReply_Cancel);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'PromptReply.cancel()';
}


}




// dart format on
