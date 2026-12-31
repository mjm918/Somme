// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'news.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$NewsEvent {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is NewsEvent);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'NewsEvent()';
}


}

/// @nodoc
class $NewsEventCopyWith<$Res>  {
$NewsEventCopyWith(NewsEvent _, $Res Function(NewsEvent) __);
}


/// Adds pattern-matching-related methods to [NewsEvent].
extension NewsEventPatterns on NewsEvent {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>({TResult Function( NewsEvent_News value)?  news,TResult Function( NewsEvent_Done value)?  done,TResult Function( NewsEvent_Asks value)?  asks,TResult Function( NewsEvent_Gone value)?  gone,required TResult orElse(),}){
final _that = this;
switch (_that) {
case NewsEvent_News() when news != null:
return news(_that);case NewsEvent_Done() when done != null:
return done(_that);case NewsEvent_Asks() when asks != null:
return asks(_that);case NewsEvent_Gone() when gone != null:
return gone(_that);case _:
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

@optionalTypeArgs TResult map<TResult extends Object?>({required TResult Function( NewsEvent_News value)  news,required TResult Function( NewsEvent_Done value)  done,required TResult Function( NewsEvent_Asks value)  asks,required TResult Function( NewsEvent_Gone value)  gone,}){
final _that = this;
switch (_that) {
case NewsEvent_News():
return news(_that);case NewsEvent_Done():
return done(_that);case NewsEvent_Asks():
return asks(_that);case NewsEvent_Gone():
return gone(_that);}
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>({TResult? Function( NewsEvent_News value)?  news,TResult? Function( NewsEvent_Done value)?  done,TResult? Function( NewsEvent_Asks value)?  asks,TResult? Function( NewsEvent_Gone value)?  gone,}){
final _that = this;
switch (_that) {
case NewsEvent_News() when news != null:
return news(_that);case NewsEvent_Done() when done != null:
return done(_that);case NewsEvent_Asks() when asks != null:
return asks(_that);case NewsEvent_Gone() when gone != null:
return gone(_that);case _:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>({TResult Function( String json)?  news,TResult Function( String? why)?  done,TResult Function()?  asks,TResult Function( String? why)?  gone,required TResult orElse(),}) {final _that = this;
switch (_that) {
case NewsEvent_News() when news != null:
return news(_that.json);case NewsEvent_Done() when done != null:
return done(_that.why);case NewsEvent_Asks() when asks != null:
return asks();case NewsEvent_Gone() when gone != null:
return gone(_that.why);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>({required TResult Function( String json)  news,required TResult Function( String? why)  done,required TResult Function()  asks,required TResult Function( String? why)  gone,}) {final _that = this;
switch (_that) {
case NewsEvent_News():
return news(_that.json);case NewsEvent_Done():
return done(_that.why);case NewsEvent_Asks():
return asks();case NewsEvent_Gone():
return gone(_that.why);}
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>({TResult? Function( String json)?  news,TResult? Function( String? why)?  done,TResult? Function()?  asks,TResult? Function( String? why)?  gone,}) {final _that = this;
switch (_that) {
case NewsEvent_News() when news != null:
return news(_that.json);case NewsEvent_Done() when done != null:
return done(_that.why);case NewsEvent_Asks() when asks != null:
return asks();case NewsEvent_Gone() when gone != null:
return gone(_that.why);case _:
  return null;

}
}

}

/// @nodoc


class NewsEvent_News extends NewsEvent {
  const NewsEvent_News({required this.json}): super._();
  

 final  String json;

/// Create a copy of NewsEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$NewsEvent_NewsCopyWith<NewsEvent_News> get copyWith => _$NewsEvent_NewsCopyWithImpl<NewsEvent_News>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is NewsEvent_News&&(identical(other.json, json) || other.json == json));
}


@override
int get hashCode => Object.hash(runtimeType,json);

@override
String toString() {
  return 'NewsEvent.news(json: $json)';
}


}

/// @nodoc
abstract mixin class $NewsEvent_NewsCopyWith<$Res> implements $NewsEventCopyWith<$Res> {
  factory $NewsEvent_NewsCopyWith(NewsEvent_News value, $Res Function(NewsEvent_News) _then) = _$NewsEvent_NewsCopyWithImpl;
@useResult
$Res call({
 String json
});




}
/// @nodoc
class _$NewsEvent_NewsCopyWithImpl<$Res>
    implements $NewsEvent_NewsCopyWith<$Res> {
  _$NewsEvent_NewsCopyWithImpl(this._self, this._then);

  final NewsEvent_News _self;
  final $Res Function(NewsEvent_News) _then;

/// Create a copy of NewsEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? json = null,}) {
  return _then(NewsEvent_News(
json: null == json ? _self.json : json // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class NewsEvent_Done extends NewsEvent {
  const NewsEvent_Done({this.why}): super._();
  

 final  String? why;

/// Create a copy of NewsEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$NewsEvent_DoneCopyWith<NewsEvent_Done> get copyWith => _$NewsEvent_DoneCopyWithImpl<NewsEvent_Done>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is NewsEvent_Done&&(identical(other.why, why) || other.why == why));
}


@override
int get hashCode => Object.hash(runtimeType,why);

@override
String toString() {
  return 'NewsEvent.done(why: $why)';
}


}

/// @nodoc
abstract mixin class $NewsEvent_DoneCopyWith<$Res> implements $NewsEventCopyWith<$Res> {
  factory $NewsEvent_DoneCopyWith(NewsEvent_Done value, $Res Function(NewsEvent_Done) _then) = _$NewsEvent_DoneCopyWithImpl;
@useResult
$Res call({
 String? why
});




}
/// @nodoc
class _$NewsEvent_DoneCopyWithImpl<$Res>
    implements $NewsEvent_DoneCopyWith<$Res> {
  _$NewsEvent_DoneCopyWithImpl(this._self, this._then);

  final NewsEvent_Done _self;
  final $Res Function(NewsEvent_Done) _then;

/// Create a copy of NewsEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? why = freezed,}) {
  return _then(NewsEvent_Done(
why: freezed == why ? _self.why : why // ignore: cast_nullable_to_non_nullable
as String?,
  ));
}


}

/// @nodoc


class NewsEvent_Asks extends NewsEvent {
  const NewsEvent_Asks(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is NewsEvent_Asks);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'NewsEvent.asks()';
}


}




/// @nodoc


class NewsEvent_Gone extends NewsEvent {
  const NewsEvent_Gone({this.why}): super._();
  

 final  String? why;

/// Create a copy of NewsEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$NewsEvent_GoneCopyWith<NewsEvent_Gone> get copyWith => _$NewsEvent_GoneCopyWithImpl<NewsEvent_Gone>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is NewsEvent_Gone&&(identical(other.why, why) || other.why == why));
}


@override
int get hashCode => Object.hash(runtimeType,why);

@override
String toString() {
  return 'NewsEvent.gone(why: $why)';
}


}

/// @nodoc
abstract mixin class $NewsEvent_GoneCopyWith<$Res> implements $NewsEventCopyWith<$Res> {
  factory $NewsEvent_GoneCopyWith(NewsEvent_Gone value, $Res Function(NewsEvent_Gone) _then) = _$NewsEvent_GoneCopyWithImpl;
@useResult
$Res call({
 String? why
});




}
/// @nodoc
class _$NewsEvent_GoneCopyWithImpl<$Res>
    implements $NewsEvent_GoneCopyWith<$Res> {
  _$NewsEvent_GoneCopyWithImpl(this._self, this._then);

  final NewsEvent_Gone _self;
  final $Res Function(NewsEvent_Gone) _then;

/// Create a copy of NewsEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? why = freezed,}) {
  return _then(NewsEvent_Gone(
why: freezed == why ? _self.why : why // ignore: cast_nullable_to_non_nullable
as String?,
  ));
}


}

// dart format on
